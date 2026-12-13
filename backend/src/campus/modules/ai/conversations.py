"""Owner-scoped assistant conversations and compatibility with the legacy chat."""

import json
import re
from dataclasses import dataclass
from datetime import datetime
from html import unescape
from typing import Annotated
from unicodedata import category, normalize
from uuid import UUID, uuid4

from fastapi import APIRouter, Query, Request, Response
from pydantic import BaseModel, ConfigDict, StringConstraints
from sqlalchemy import ColumnElement, delete, func, or_, select, tuple_, update
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.web import (
    ApiRoute,
    CurrentUser,
    DbSession,
    Instant,
    Page,
    PageQuery,
    Problem,
    ProblemError,
    ProblemType,
    api_router,
    paginate,
)
from campus.core.web.auth import digest
from campus.core.web.problems import NOT_FOUND, VALIDATION_FAILED
from campus.core.web.routing import IDEMPOTENCY_KEY_REUSED
from campus.modules.ai.attachments import forget_unreferenced_photos
from campus.modules.ai.models import AssistantConversation, AssistantTurn
from campus.modules.identity import User

CONVERSATIONS = "/me/assistant/conversations"
CONVERSATION = CONVERSATIONS + "/{conversation_id}"
# Refuse exceptionally large snapshots instead of allocating unbounded memory
# or silently dropping part of the selected, retained history.
_BRANCH_TURNS_MAX = 500
# Fail closed: branches copy prose rather than exporting links or HTML. Reject
# a whole line rather than guessing how a nested or disguised link is parsed.
_LINK_SYNTAX = re.compile(
    r"[\[\]<>/@\\]|(?<=\w)[.:](?=\S)|[?#](?=\w)|[^\s]%(?=[0-9a-fA-F]{2})"
)
CONVERSATION_LIMIT = ProblemType(
    "assistant-conversation-limit",
    409,
    N_("You have reached the assistant conversation limit."),
    N_("Delete an existing conversation before starting a new one."),
)

router = api_router()


class ConversationCreateRoute(ApiRoute):
    # A retry reads the private conversation. Replaying a second generic
    # response snapshot would keep returning it even after deletion.
    stores_mutation_response = False


creation = APIRouter(route_class=ConversationCreateRoute)


class AssistantConversationOutput(BaseModel):
    id: UUID
    created_at: Instant
    title: str | None
    is_default: bool


_ConversationTitle = Annotated[
    str, StringConstraints(strip_whitespace=True, min_length=1, max_length=120)
]


class AssistantConversationTitle(BaseModel):
    title: _ConversationTitle


class AssistantBranchRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    turn_id: UUID
    title: _ConversationTitle | None = None


async def lock_assistant_owner(session: AsyncSession, user_id: UUID) -> None:
    await session.execute(
        select(
            func.pg_advisory_xact_lock(func.hashtextextended(f"assistant:{user_id}", 0))
        )
    )


async def require_active_owner(session: AsyncSession, user_id: UUID) -> None:
    # Recheck under the shared advisory lock: a request authenticated before
    # erasure must not recreate private data after erasure has committed.
    if (
        await session.scalar(
            select(User.id).where(User.id == user_id, User.anonymized_at.is_(None))
        )
        is None
    ):
        raise ProblemError(NOT_FOUND)


async def get_conversation(
    session: AsyncSession, user_id: UUID, conversation_id: UUID | None
) -> AssistantConversation:
    owned = select(AssistantConversation).where(
        AssistantConversation.user_id == user_id,
        AssistantConversation.deleted_at.is_(None),
    )
    if conversation_id is not None:
        row = await session.scalar(
            owned.where(AssistantConversation.id == conversation_id)
        )
        if row is None:
            raise ProblemError(NOT_FOUND)
        return row
    default = owned.where(AssistantConversation.is_default)
    row = await session.scalar(default)
    if row is None:
        await lock_assistant_owner(session, user_id)
        await require_active_owner(session, user_id)
        row = await session.scalar(default)
        if row is None:
            row = AssistantConversation(user_id=user_id, is_default=True)
            session.add(row)
            await session.flush()
    return row


def conversation_turns(
    user_id: UUID, conversation_id: UUID
) -> tuple[ColumnElement[bool], ColumnElement[bool]]:
    return (
        AssistantTurn.user_id == user_id,
        AssistantTurn.conversation_id == conversation_id,
    )


async def clear_conversation(
    session: AsyncSession, user_id: UUID, conversation_id: UUID, settings: Settings
) -> None:
    photos = await session.scalars(
        delete(AssistantTurn)
        .where(*conversation_turns(user_id, conversation_id))
        .returning(AssistantTurn.photo_ids)
    )
    await forget_unreferenced_photos(
        session, user_id, {photo_id for ids in photos for photo_id in ids}, settings
    )


@router.get(CONVERSATIONS)
async def list_assistant_conversations(  # noqa: PLR0913 - route context, paging and scope
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    page: PageQuery,
    *,
    q: Annotated[str | None, Query(max_length=120)] = None,
) -> Page[AssistantConversationOutput]:
    """List private conversations, optionally searching titles and retained turns."""
    response.headers["Cache-Control"] = "private, no-store"
    user_id = principal.user_id
    settings: Settings = request.app.state.settings
    await get_conversation(session, user_id, None)
    query = select(AssistantConversation).where(
        AssistantConversation.user_id == user_id,
        AssistantConversation.deleted_at.is_(None),
    )
    term = (q or "").strip()
    if term:
        history_matches = (
            select(AssistantTurn.id)
            .where(
                AssistantTurn.user_id == user_id,
                AssistantTurn.conversation_id == AssistantConversation.id,
                AssistantTurn.answer.is_not(None),
                AssistantTurn.created_at
                > clock.now() - settings.assistant_history_retention,
                or_(
                    AssistantTurn.prompt.icontains(term, autoescape=True),
                    AssistantTurn.answer.icontains(term, autoescape=True),
                ),
            )
            .exists()
        )
        query = query.where(
            or_(
                AssistantConversation.title.icontains(term, autoescape=True),
                history_matches,
            )
        )
    # created_at/id never change during paging, unlike last activity or title.
    return await paginate(
        session,
        query.order_by(
            AssistantConversation.created_at.desc(), AssistantConversation.id.desc()
        ),
        page,
        AssistantConversationOutput,
        settings=settings,
        context=f"assistant-conversations:{user_id}:{term}",
    )


@creation.post(
    CONVERSATIONS,
    status_code=201,
    responses={404: {"model": Problem}, 409: {"model": Problem}},
)
async def create_assistant_conversation(
    request: Request, response: Response, session: DbSession, principal: CurrentUser
) -> AssistantConversationOutput:
    """Create an empty private conversation; the same request key reuses it."""
    response.headers["Cache-Control"] = "private, no-store"
    user_id = principal.user_id
    settings: Settings = request.app.state.settings
    await lock_assistant_owner(session, user_id)
    await require_active_owner(session, user_id)
    row, _ = await _create_owned(
        session, user_id, request.state.idempotency_key, settings
    )
    return AssistantConversationOutput.model_validate(row, from_attributes=True)


@dataclass(frozen=True)
class _BranchCreation:
    digest: str
    title: str | None


async def _create_owned(
    session: AsyncSession,
    user_id: UUID,
    key: UUID,
    settings: Settings,
    *,
    branch: _BranchCreation | None = None,
) -> tuple[AssistantConversation, bool]:
    """Create or replay under the existing assistant owner transaction lock."""
    binding = branch.digest if branch is not None else None
    row = await session.scalar(
        select(AssistantConversation).where(
            AssistantConversation.user_id == user_id,
            AssistantConversation.create_key == key,
        )
    )
    if row is not None:
        if row.created_at > clock.now() - settings.idempotency_key_ttl:
            if row.deleted_at is not None:
                raise ProblemError(NOT_FOUND)
            if row.branch_key_digest != binding:
                raise ProblemError(IDEMPOTENCY_KEY_REUSED)
            return row, False
        if row.deleted_at is None:
            row.create_key = None
            row.branch_key_digest = None
        else:
            await session.delete(row)
        await session.flush()
    count = await session.scalar(
        select(func.count())
        .select_from(AssistantConversation)
        .where(
            AssistantConversation.user_id == user_id,
            AssistantConversation.is_default.is_(False),
            AssistantConversation.deleted_at.is_(None),
        )
    )
    if count is not None and count >= settings.assistant_conversation_limit:
        raise ProblemError(CONVERSATION_LIMIT)
    row = AssistantConversation(
        user_id=user_id,
        is_default=False,
        create_key=key,
        branch_key_digest=binding,
        title=branch.title if branch is not None else None,
    )
    session.add(row)
    await session.flush()
    return row, True


def _branch_text(text: str) -> str:
    # Preserve ordinary text, including safe Unicode and times (handled below).
    result: list[str] = []
    for line in text.splitlines():
        normalized = normalize("NFKC", unescape(line))
        if any(category(char).startswith("C") and char != "\t" for char in normalized):
            continue
        # Accept digits:digits without allowing URI schemes such as urn:... .
        probe = re.sub(r"(?<!\w)[0-9]{1,2}:[0-9]{2}(?!\w)", "", normalized)
        if not _LINK_SYNTAX.search(probe):
            result.append(normalized)
    return "\n".join(result).strip()


async def _branch_prefix(
    session: AsyncSession,
    user_id: UUID,
    conversation_id: UUID,
    turn_id: UUID,
    cutoff: datetime,
) -> list[tuple[datetime, str, str]]:
    scope = (
        *conversation_turns(user_id, conversation_id),
        AssistantTurn.answer.is_not(None),
        AssistantTurn.created_at > cutoff,
    )
    anchor = (
        select(AssistantTurn.created_at, AssistantTurn.id)
        .where(*scope, AssistantTurn.id == turn_id)
        .cte("branch_anchor")
    )
    result = await session.execute(
        select(
            AssistantTurn.id,
            AssistantTurn.created_at,
            AssistantTurn.prompt,
            AssistantTurn.answer,
        )
        .select_from(AssistantTurn)
        .join(
            anchor,
            tuple_(AssistantTurn.created_at, AssistantTurn.id)
            <= tuple_(anchor.c.created_at, anchor.c.id),
        )
        .where(*scope)
        .order_by(AssistantTurn.created_at, AssistantTurn.id)
        .limit(_BRANCH_TURNS_MAX + 1)
    )
    rows = result.all()
    if len(rows) > _BRANCH_TURNS_MAX:
        raise ProblemError(VALIDATION_FAILED)
    if not rows or rows[-1].id != turn_id:
        raise ProblemError(NOT_FOUND)
    projected = []
    for source, created, prompt, answer in rows:
        safe_prompt = _branch_text(prompt)
        safe_answer = _branch_text(answer or "")
        if safe_prompt and safe_answer:
            projected.append((created, safe_prompt, safe_answer))
        elif source == turn_id:
            raise ProblemError(NOT_FOUND)
    return projected


@creation.post(
    CONVERSATION + "/branches",
    status_code=201,
    responses={
        404: {"model": Problem},
        409: {"model": Problem},
        422: {"model": Problem},
    },
)
async def branch_assistant_conversation(  # noqa: PLR0913 - route and owner context
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    *,
    conversation_id: UUID,
    body: AssistantBranchRequest,
) -> AssistantConversationOutput:
    """Copy the retained text through a selected completed exchange."""
    response.headers["Cache-Control"] = "private, no-store"
    user_id = principal.user_id
    settings: Settings = request.app.state.settings
    await lock_assistant_owner(session, user_id)
    await require_active_owner(session, user_id)
    await get_conversation(session, user_id, conversation_id)
    if body.title is not None and any(
        category(char).startswith("C") for char in body.title
    ):
        raise ProblemError(VALIDATION_FAILED)
    prefix = await _branch_prefix(
        session,
        user_id,
        conversation_id,
        body.turn_id,
        clock.now() - settings.assistant_history_retention,
    )
    row, created = await _create_owned(
        session,
        user_id,
        request.state.idempotency_key,
        settings,
        branch=_BranchCreation(
            digest(
                settings,
                "assistant-branch:"
                + json.dumps(
                    [str(user_id), str(conversation_id), str(body.turn_id), body.title]
                ),
            ),
            body.title,
        ),
    )
    if created:
        # Random new IDs must preserve original order for tied timestamps.
        ids = sorted(uuid4() for _ in prefix)
        session.add_all(
            AssistantTurn(
                id=turn_id,
                user_id=user_id,
                conversation_id=row.id,
                created_at=created_at,
                prompt=prompt,
                answer=answer,
                tokens=0,
            )
            for turn_id, (created_at, prompt, answer) in zip(ids, prefix, strict=True)
        )
    return AssistantConversationOutput.model_validate(row, from_attributes=True)


@router.put(
    CONVERSATION + "/title", status_code=204, responses={404: {"model": Problem}}
)
async def rename_assistant_conversation(
    session: DbSession,
    principal: CurrentUser,
    conversation_id: UUID,
    body: AssistantConversationTitle,
) -> None:
    """Rename one of your private conversations."""
    if "\x00" in body.title:
        raise ProblemError(VALIDATION_FAILED)
    await lock_assistant_owner(session, principal.user_id)
    row = await get_conversation(session, principal.user_id, conversation_id)
    row.title = body.title


@router.delete(CONVERSATION, status_code=204, responses={404: {"model": Problem}})
async def delete_assistant_conversation(
    request: Request, session: DbSession, principal: CurrentUser, conversation_id: UUID
) -> None:
    """Delete a conversation, or reset the original default conversation."""
    settings: Settings = request.app.state.settings
    await lock_assistant_owner(session, principal.user_id)
    row = await get_conversation(session, principal.user_id, conversation_id)
    await clear_conversation(session, principal.user_id, row.id, settings)
    now = clock.now()
    if row.is_default:
        row.title = None
        return

    # Test the live key in the same statement that writes the marker so a
    # concurrent retention run cannot leave a tombstone without a key.
    marker = await session.scalar(
        update(AssistantConversation)
        .where(
            AssistantConversation.id == row.id,
            AssistantConversation.user_id == principal.user_id,
            AssistantConversation.create_key.is_not(None),
            AssistantConversation.created_at > now - settings.idempotency_key_ttl,
        )
        .values(title=None, deleted_at=now)
        .returning(AssistantConversation.id)
    )
    if marker is None:
        await session.delete(row)


router.include_router(creation)
