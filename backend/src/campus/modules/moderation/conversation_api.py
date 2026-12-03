"""Case-bound access to correspondence for the moderation panel."""

from dataclasses import dataclass
from typing import Any
from uuid import UUID

from botocore.exceptions import BotoCoreError, ClientError
from fastapi import Depends, Request, Response
from pydantic import BaseModel, ConfigDict
from sqlalchemy import Select, select, tuple_
from sqlalchemy.orm import load_only

from campus.core.audit import record_conversation_access
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.storage import Storage, storage_io
from campus.core.web import DbSession, Instant, Page, PageQuery, api_router, paginate
from campus.core.web.problems import NOT_FOUND, Problem, ProblemError, ProblemType
from campus.modules.chat import (
    Chat,
    ChatMessageHistory,
    ChatMessageSnapshot,
    ChatMessageSnapshotPhoto,
)
from campus.modules.files import File
from campus.modules.identity import Permissions, Role, require_roles
from campus.modules.listings import Listing
from campus.modules.moderation.disputes import case_participants
from campus.modules.moderation.models import (
    Complaint,
    ComplaintCase,
    ComplaintCaseStatus,
    ComplaintStatus,
    ComplaintTargetType,
    Dispute,
    DisputeStatus,
)

router = api_router(
    tags=["Moderation correspondence"],
    responses={404: {"model": Problem}},
    dependencies=[Depends(require_roles(Role.MODERATOR, Role.ADMINISTRATOR))],
)
COMPLAINT_PATH = "/complaint-cases/{case_id}/complaints/{complaint_id}/messages"
DISPUTE_PATH = "/disputes/{dispute_id}/chat/messages"
MESSAGE_PATH = "/{chat_id}/{message_id}"
PHOTO_PATH = "/photos/{file_id}"
NO_STORE = "private, no-store"

PHOTO_UNAVAILABLE = ProblemType(
    "moderation_photo_unavailable",
    503,
    N_("Photo unavailable"),
    N_("The evidence photo could not be retrieved. Try again later."),
)
HISTORY_CHANGED = ProblemType(
    "moderation_history_changed",
    409,
    N_("Chat history changed"),
    N_("A message was edited or deleted during this request. Reload the history."),
)
PHOTO_RESPONSES: dict[int | str, dict[str, Any]] = {
    200: {
        "content": {"image/jpeg": {"schema": {"type": "string", "format": "binary"}}},
        "description": "Processed photo bytes. Requires current access to the case.",
    },
    503: {"model": Problem},
}


class ComplaintMessageOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    chat_id: UUID
    message_id: UUID
    sender_id: UUID
    sequence: int
    text: str
    version: int
    message_created_at: Instant
    captured_at: Instant


class ComplaintMessageList(BaseModel):
    items: list[ComplaintMessageOut]


class ComplaintMessageDetail(ComplaintMessageOut):
    photo_ids: list[UUID]


class MessagePosition(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: UUID
    sequence: int
    version: int


class DisputeMessageOut(MessagePosition):
    chat_id: UUID
    sender_id: UUID
    text: str
    created_at: Instant
    reply_to_id: UUID | None


class DisputeMessageDetail(DisputeMessageOut):
    photo_ids: list[UUID]


@dataclass(frozen=True, slots=True)
class ConversationBasis:
    kind: str
    id: UUID
    participants: set[UUID]

    async def audit(
        self,
        session: DbSession,
        actor_id: UUID,
        access: str,
        message_ids: list[UUID],
        *,
        file_id: UUID | None = None,
    ) -> None:
        await record_conversation_access(
            session,
            actor_id=actor_id,
            object_type=self.kind,
            object_id=self.id,
            reason=f"{self.kind}:{self.id}",
            participant_ids=self.participants,
            first_message_id=message_ids[0] if message_ids else None,
            last_message_id=message_ids[-1] if message_ids else None,
            message_count=len(message_ids),
            access=access,
            file_id=file_id,
        )


async def complaint_basis(
    session: DbSession, case_id: UUID, complaint_id: UUID
) -> ConversationBasis:
    case = await session.scalar(
        select(ComplaintCase)
        .where(
            ComplaintCase.id == case_id,
            ComplaintCase.status == ComplaintCaseStatus.OPEN,
            ComplaintCase.target_type == ComplaintTargetType.MESSAGE,
        )
        .with_for_update(read=True)
    )
    if case is None:
        raise ProblemError(NOT_FOUND)
    reporter_id = await session.scalar(
        select(Complaint.reporter_id).where(
            Complaint.case_id == case_id,
            Complaint.id == complaint_id,
            Complaint.status == ComplaintStatus.OPEN,
        )
    )
    if reporter_id is None:
        raise ProblemError(NOT_FOUND)
    participants = {reporter_id}
    if case.author_id is not None:
        participants.add(case.author_id)
    return ConversationBasis("complaint", complaint_id, participants)


async def dispute_basis(
    session: DbSession, dispute_id: UUID
) -> tuple[ConversationBasis, UUID]:
    row = (
        await session.execute(
            select(Dispute, Listing, Chat.id)
            .join(Listing, Listing.id == Dispute.listing_id)
            .join(
                Chat,
                (Chat.interaction_id == Dispute.interaction_id)
                & (Chat.listing_id == Dispute.listing_id),
            )
            .where(Dispute.id == dispute_id, Dispute.status == DisputeStatus.OPEN)
            .with_for_update(read=True, of=(Dispute, Chat))
        )
    ).one_or_none()
    if row is None:
        raise ProblemError(NOT_FOUND)
    dispute, listing, chat_id = row
    return ConversationBasis(
        "dispute", dispute_id, await case_participants(session, dispute, listing)
    ), chat_id


def snapshot_filter(
    complaint_id: UUID, chat_id: UUID, message_id: UUID
) -> Select[tuple[ChatMessageSnapshot]]:
    return select(ChatMessageSnapshot).where(
        ChatMessageSnapshot.complaint_id == complaint_id,
        ChatMessageSnapshot.chat_id == chat_id,
        ChatMessageSnapshot.message_id == message_id,
    )


def history_query(chat_id: UUID) -> Select[tuple[ChatMessageHistory]]:
    return select(ChatMessageHistory).where(
        ChatMessageHistory.chat_id == chat_id,
        ChatMessageHistory.deleted_at.is_(None),
    )


async def photo_response(settings: Settings, key: str) -> Response:
    try:
        data = await storage_io(Storage(settings).read, key + "/photo")
    except (BotoCoreError, ClientError, RuntimeError) as error:
        raise ProblemError(PHOTO_UNAVAILABLE) from error
    if not data or len(data) > settings.photo_max_bytes:
        raise ProblemError(PHOTO_UNAVAILABLE)
    return Response(
        data,
        media_type="image/jpeg",
        headers={"Cache-Control": NO_STORE, "X-Content-Type-Options": "nosniff"},
    )


@router.get(COMPLAINT_PATH)
async def list_complaint_messages(
    case_id: UUID,
    complaint_id: UUID,
    response: Response,
    session: DbSession,
    permissions: Permissions,
) -> ComplaintMessageList:
    """Read only the immutable messages attached to one open complaint."""
    basis = await complaint_basis(session, case_id, complaint_id)
    scope = select(ChatMessageSnapshot).where(
        ChatMessageSnapshot.complaint_id == complaint_id
    )
    order = (ChatMessageSnapshot.sequence, ChatMessageSnapshot.message_id)
    ids = list(
        await session.scalars(
            scope.with_only_columns(ChatMessageSnapshot.message_id).order_by(*order)
        )
    )
    await basis.audit(session, permissions.user_id, "list", ids)
    snapshots = await session.scalars(
        scope.where(ChatMessageSnapshot.message_id.in_(ids)).order_by(*order)
    )
    response.headers["Cache-Control"] = NO_STORE
    return ComplaintMessageList(
        items=[ComplaintMessageOut.model_validate(row) for row in snapshots]
    )


@router.get(COMPLAINT_PATH + MESSAGE_PATH)
async def get_complaint_message(  # noqa: PLR0913, PLR0917 - request context
    case_id: UUID,
    complaint_id: UUID,
    chat_id: UUID,
    message_id: UUID,
    response: Response,
    session: DbSession,
    permissions: Permissions,
) -> ComplaintMessageDetail:
    """Read an attached snapshot and discover its photo IDs."""
    basis = await complaint_basis(session, case_id, complaint_id)
    query = snapshot_filter(complaint_id, chat_id, message_id)
    snapshot_id = await session.scalar(query.with_only_columns(ChatMessageSnapshot.id))
    if snapshot_id is None:
        raise ProblemError(NOT_FOUND)
    await basis.audit(session, permissions.user_id, "detail", [message_id])
    snapshot = await session.scalar(query)
    if snapshot is None:
        raise ProblemError(NOT_FOUND)
    photo_ids = await session.scalars(
        select(ChatMessageSnapshotPhoto.file_id)
        .where(ChatMessageSnapshotPhoto.snapshot_id == snapshot_id)
        .order_by(ChatMessageSnapshotPhoto.position, ChatMessageSnapshotPhoto.file_id)
    )
    response.headers["Cache-Control"] = NO_STORE
    return ComplaintMessageDetail(
        **ComplaintMessageOut.model_validate(snapshot).model_dump(),
        photo_ids=list(photo_ids),
    )


@router.get(
    COMPLAINT_PATH + MESSAGE_PATH + PHOTO_PATH,
    response_class=Response,
    responses=PHOTO_RESPONSES,
)
async def download_complaint_photo(  # noqa: PLR0913, PLR0917 - request context
    case_id: UUID,
    complaint_id: UUID,
    chat_id: UUID,
    message_id: UUID,
    file_id: UUID,
    request: Request,
    session: DbSession,
    permissions: Permissions,
) -> Response:
    """Download a snapshot photo after checking the case and recording access."""
    basis = await complaint_basis(session, case_id, complaint_id)
    snapshot = snapshot_filter(complaint_id, chat_id, message_id).with_only_columns(
        ChatMessageSnapshot.id
    )
    key = await session.scalar(
        select(ChatMessageSnapshotPhoto.key).where(
            ChatMessageSnapshotPhoto.snapshot_id == snapshot.scalar_subquery(),
            ChatMessageSnapshotPhoto.file_id == file_id,
        )
    )
    if key is None:
        raise ProblemError(NOT_FOUND)
    await basis.audit(
        session, permissions.user_id, "download", [message_id], file_id=file_id
    )
    return await photo_response(request.app.state.settings, key)


@router.get(DISPUTE_PATH, responses={409: {"model": Problem}})
async def list_dispute_messages(  # noqa: PLR0913, PLR0917 - request context
    dispute_id: UUID,
    request: Request,
    response: Response,
    session: DbSession,
    permissions: Permissions,
    page: PageQuery,
) -> Page[DisputeMessageOut]:
    """Read visible history of the exact interaction chat, newest first."""
    basis, chat_id = await dispute_basis(session, dispute_id)
    history = history_query(chat_id)
    positions = await paginate(
        session,
        history.options(
            load_only(
                ChatMessageHistory.id,
                ChatMessageHistory.sequence,
                ChatMessageHistory.version,
                raiseload=True,
            )
        ).order_by(ChatMessageHistory.sequence.desc(), ChatMessageHistory.id.desc()),
        page,
        MessagePosition,
        settings=request.app.state.settings,
        context=f"dispute-chat:{dispute_id}:{chat_id}",
    )
    items = positions.items
    await basis.audit(session, permissions.user_id, "list", [item.id for item in items])
    messages = await session.scalars(
        history.where(
            tuple_(ChatMessageHistory.id, ChatMessageHistory.version).in_(
                [(item.id, item.version) for item in items]
            )
        )
    )
    by_id = {row.id: DisputeMessageOut.model_validate(row) for row in messages}
    if len(by_id) != len(items):
        raise ProblemError(HISTORY_CHANGED)
    response.headers["Cache-Control"] = NO_STORE
    return Page[DisputeMessageOut](
        items=[by_id[item.id] for item in items], next_page=positions.next_page
    )


@router.get(DISPUTE_PATH + MESSAGE_PATH, responses={409: {"model": Problem}})
async def get_dispute_message(  # noqa: PLR0913, PLR0917 - request context
    dispute_id: UUID,
    chat_id: UUID,
    message_id: UUID,
    response: Response,
    session: DbSession,
    permissions: Permissions,
) -> DisputeMessageDetail:
    """Read one visible message and discover its photo IDs."""
    basis, allowed_chat = await dispute_basis(session, dispute_id)
    if chat_id != allowed_chat:
        raise ProblemError(NOT_FOUND)
    query = history_query(chat_id).where(ChatMessageHistory.id == message_id)
    version = await session.scalar(query.with_only_columns(ChatMessageHistory.version))
    if version is None:
        raise ProblemError(NOT_FOUND)
    await basis.audit(session, permissions.user_id, "detail", [message_id])
    message = await session.scalar(query.where(ChatMessageHistory.version == version))
    if message is None:
        raise ProblemError(HISTORY_CHANGED)
    photo_ids = await session.scalars(
        select(File.id)
        .where(
            File.chat_id == chat_id,
            File.message_id == message_id,
            File.purpose == "chat_photo",
            File.status == "ready",
        )
        .order_by(File.message_position, File.id)
    )
    response.headers["Cache-Control"] = NO_STORE
    return DisputeMessageDetail(
        **DisputeMessageOut.model_validate(message).model_dump(),
        photo_ids=list(photo_ids),
    )


@router.get(
    DISPUTE_PATH + MESSAGE_PATH + PHOTO_PATH,
    response_class=Response,
    responses=PHOTO_RESPONSES,
)
async def download_dispute_photo(  # noqa: PLR0913, PLR0917 - request context
    dispute_id: UUID,
    chat_id: UUID,
    message_id: UUID,
    file_id: UUID,
    request: Request,
    session: DbSession,
    permissions: Permissions,
) -> Response:
    """Download a photo attached to a visible message of the disputed chat."""
    basis, allowed_chat = await dispute_basis(session, dispute_id)
    if chat_id != allowed_chat:
        raise ProblemError(NOT_FOUND)
    key = await session.scalar(
        select(File.key)
        .join(
            ChatMessageHistory,
            (ChatMessageHistory.id == File.message_id)
            & (ChatMessageHistory.chat_id == File.chat_id),
        )
        .where(
            File.id == file_id,
            File.chat_id == chat_id,
            File.message_id == message_id,
            File.purpose == "chat_photo",
            File.status == "ready",
            ChatMessageHistory.deleted_at.is_(None),
        )
        .with_for_update(read=True, of=File)
    )
    if key is None:
        raise ProblemError(NOT_FOUND)
    await basis.audit(
        session, permissions.user_id, "download", [message_id], file_id=file_id
    )
    return await photo_response(request.app.state.settings, key)
