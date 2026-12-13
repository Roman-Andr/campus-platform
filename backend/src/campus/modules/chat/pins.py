"""Shared pins for ordinary chat, checked against live membership and history."""

from uuid import UUID

from fastapi import Depends, Response
from pydantic import BaseModel
from sqlalchemy import and_, delete, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.i18n import N_
from campus.core.web import (
    CurrentUser,
    DbSession,
    Instant,
    ProblemError,
    ProblemType,
    api_router,
)
from campus.core.web.problems import NOT_FOUND
from campus.core.web.routing import replayed_response
from campus.modules.chat.groups import organizer_id
from campus.modules.chat.models import (
    PERSONAL_KIND,
    Chat,
    ChatMember,
    ChatMessage,
    ChatMessageArchive,
    ChatMessageHistory,
    ChatMessagePin,
)
from campus.modules.chat.service import CHAT_NOT_FOUND, require_membership
from campus.modules.identity import FORBIDDEN
from campus.modules.listings import Listing

router = api_router(tags=["Chats"])
_MAX_PINS = 5
_PIN_PATH = "/{chat_id}/pins/{message_id}"
PIN_LIMIT = ProblemType(
    "chat_pin_limit", 409, N_("This chat already has five pinned messages.")
)


class ChatPinReference(BaseModel):
    message_id: UUID
    sequence: int
    pinned_at: Instant


class ChatPins(BaseModel):
    can_manage: bool
    items: list[ChatPinReference]


@router.get("/{chat_id}/pins")
async def list_chat_pins(
    chat_id: UUID, response: Response, session: DbSession, principal: CurrentUser
) -> ChatPins:
    """List bounded references to current messages, never a copied preview."""
    pin = ChatMessagePin
    history = ChatMessageHistory
    visible = (
        select(pin.chat_id, pin.message_id, pin.message_sequence, pin.pinned_at)
        .join(
            history,
            and_(
                history.chat_id == pin.chat_id,
                history.id == pin.message_id,
                history.sequence == pin.message_sequence,
                history.deleted_at.is_(None),
            ),
        )
        .where(pin.chat_id == chat_id)
        .subquery()
    )
    rows = (
        await session.execute(
            select(
                Chat.kind,
                Listing.author_id,
                visible.c.message_id,
                visible.c.message_sequence,
                visible.c.pinned_at,
            )
            .select_from(Chat)
            .join(ChatMember, ChatMember.chat_id == Chat.id)
            .outerjoin(Listing, Listing.id == Chat.listing_id)
            .outerjoin(visible, visible.c.chat_id == Chat.id)
            .where(
                Chat.id == chat_id,
                ChatMember.user_id == principal.user_id,
                ChatMember.left_at.is_(None),
            )
            .order_by(
                visible.c.pinned_at.desc(),
                visible.c.message_sequence.desc(),
                visible.c.message_id.desc(),
            )
            .limit(_MAX_PINS)
        )
    ).all()
    if not rows:
        raise ProblemError(CHAT_NOT_FOUND)
    kind, organizer, *_ = rows[0]
    response.headers["Cache-Control"] = "private, no-store"
    return ChatPins(
        can_manage=kind == PERSONAL_KIND or organizer == principal.user_id,
        items=[
            ChatPinReference(
                message_id=message_id, sequence=sequence, pinned_at=pinned_at
            )
            for _, _, message_id, sequence, pinned_at in rows
            if message_id is not None
        ],
    )


async def _authorized_sequence(
    session: AsyncSession, chat_id: UUID, message_id: UUID, user_id: UUID
) -> int:
    await require_membership(session, chat_id, user_id)
    # Serialize pin writers and membership changes without blocking the FK
    # key-share needed when a message edit/delete writes its history version.
    if (
        await session.scalar(
            select(Chat.id)
            .where(Chat.id == chat_id)
            .with_for_update(of=Chat, key_share=True)
        )
        is None
    ):
        raise ProblemError(CHAT_NOT_FOUND)
    # A wait for the chat lock must not reuse a membership snapshot or role.
    chat = await require_membership(session, chat_id, user_id)
    if chat.kind != PERSONAL_KIND and await organizer_id(session, chat) != user_id:
        raise ProblemError(FORBIDDEN)

    # Lock only an exact chat-scoped source; never lock the retention view.
    for table in (ChatMessage, ChatMessageArchive):
        sequence = await session.scalar(
            select(table.sequence)
            .where(
                table.chat_id == chat_id,
                table.id == message_id,
                table.deleted_at.is_(None),
            )
            .with_for_update(of=table)
        )
        if sequence is not None:
            return sequence
    raise ProblemError(NOT_FOUND)


async def _authorize_replay(
    chat_id: UUID, message_id: UUID, session: DbSession, principal: CurrentUser
) -> None:
    if replayed_response() is not None:
        await _authorized_sequence(session, chat_id, message_id, principal.user_id)


async def _prune_stale(session: AsyncSession, chat_id: UUID) -> None:
    pin = ChatMessagePin
    history = ChatMessageHistory
    exists = (
        select(history.id)
        .where(
            history.chat_id == pin.chat_id,
            history.id == pin.message_id,
            history.sequence == pin.message_sequence,
            history.deleted_at.is_(None),
        )
        .exists()
    )
    await session.execute(delete(pin).where(pin.chat_id == chat_id, ~exists))


@router.put(_PIN_PATH, status_code=204, dependencies=[Depends(_authorize_replay)])
async def pin_chat_message(
    chat_id: UUID, message_id: UUID, session: DbSession, principal: CurrentUser
) -> Response:
    """Pin a currently visible message, without eviction or a notification."""
    sequence = await _authorized_sequence(
        session, chat_id, message_id, principal.user_id
    )
    await _prune_stale(session, chat_id)
    if await session.get(ChatMessagePin, (chat_id, message_id)) is None:
        count = await session.scalar(
            select(func.count())
            .select_from(ChatMessagePin)
            .where(ChatMessagePin.chat_id == chat_id)
        )
        if count is not None and count >= _MAX_PINS:
            raise ProblemError(PIN_LIMIT)
        session.add(
            ChatMessagePin(
                chat_id=chat_id,
                message_id=message_id,
                message_sequence=sequence,
                pinned_at=clock.now(),
            )
        )
    return Response(status_code=204)


@router.delete(_PIN_PATH, status_code=204, dependencies=[Depends(_authorize_replay)])
async def unpin_chat_message(
    chat_id: UUID, message_id: UUID, session: DbSession, principal: CurrentUser
) -> Response:
    """Remove the shared pin if present; the source must still be visible."""
    await _authorized_sequence(session, chat_id, message_id, principal.user_id)
    await session.execute(
        delete(ChatMessagePin).where(
            ChatMessagePin.chat_id == chat_id,
            ChatMessagePin.message_id == message_id,
        )
    )
    return Response(status_code=204)
