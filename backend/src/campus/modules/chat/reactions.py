"""Curated ordinary-chat reactions, not a message revision.

Reactions are read in bounded batches. Do not broadcast unknown chat events:
older clients treat them as a request for full history catch-up.
"""

from collections import defaultdict
from typing import Annotated
from uuid import UUID

from fastapi import Depends, Query, Request, Response
from pydantic import BaseModel, ConfigDict
from sqlalchemy import and_, delete, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.anonymization import AccountAnonymized, on_account_anonymized
from campus.core.web import CurrentUser, DbSession, ProblemError, api_router
from campus.core.web.problems import NOT_FOUND, VALIDATION_FAILED
from campus.core.web.routing import replayed_response
from campus.modules.chat.models import (
    Chat,
    ChatMember,
    ChatMessageHistory,
    ChatMessageReaction,
    ChatReactionKind,
)
from campus.modules.chat.service import (
    CHAT_FORBIDDEN,
    locked_stored_message,
    personal_peer,
    require_membership,
)
from campus.modules.identity import serialize_contact_pair
from campus.modules.listings import can_contact

router = api_router(tags=["Chats"])
_MAX_REACTION_BATCH = 40
_REACTION_PATH = "/{chat_id}/messages/{message_id}/reaction"


class ChatReactionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    kind: ChatReactionKind


class ChatReactionCount(BaseModel):
    kind: ChatReactionKind
    count: int


class ChatMessageReactions(BaseModel):
    message_id: UUID
    counts: list[ChatReactionCount]
    own_kind: ChatReactionKind | None


class ChatReactionBatch(BaseModel):
    items: list[ChatMessageReactions]


@router.get("/{chat_id}/message-reactions")
async def list_message_reactions(
    chat_id: UUID,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    message_ids: Annotated[
        list[UUID],
        Query(alias="message_id", min_length=1, max_length=_MAX_REACTION_BATCH),
    ],
) -> ChatReactionBatch:
    """Return counts and your reaction to already-loaded visible messages."""
    if len(set(message_ids)) != len(message_ids):
        raise ProblemError(VALIDATION_FAILED)
    user_id = principal.user_id
    await require_membership(session, chat_id, user_id)
    history = ChatMessageHistory
    reaction = ChatMessageReaction
    rows = await session.execute(
        select(
            history.id,
            reaction.kind,
            func.count(reaction.user_id),
            func.bool_or(reaction.user_id == user_id),
        )
        .select_from(history)
        .join(ChatMember, ChatMember.chat_id == history.chat_id)
        .outerjoin(
            reaction,
            and_(
                reaction.chat_id == history.chat_id, reaction.message_id == history.id
            ),
        )
        .where(
            history.chat_id == chat_id,
            history.id.in_(message_ids),
            history.deleted_at.is_(None),
            ChatMember.user_id == user_id,
            ChatMember.left_at.is_(None),
        )
        .group_by(history.id, reaction.kind)
    )
    counts: dict[UUID, dict[ChatReactionKind, int]] = defaultdict(dict)
    selected: dict[UUID, ChatReactionKind] = {}
    for message_id, kind, count, is_mine in rows:
        bucket = counts[message_id]
        if kind is not None:
            choice = ChatReactionKind(kind)
            bucket[choice] = count
            if is_mine:
                selected[message_id] = choice
    if not counts:
        # A leave between the initial gate and aggregate cannot leak rows.
        await require_membership(session, chat_id, user_id)
    response.headers["Cache-Control"] = "private, no-store"
    return ChatReactionBatch(
        items=[
            ChatMessageReactions(
                message_id=message_id,
                counts=[
                    ChatReactionCount(kind=kind, count=counts[message_id][kind])
                    for kind in ChatReactionKind
                    if kind in counts[message_id]
                ],
                own_kind=selected.get(message_id),
            )
            for message_id in message_ids
            if message_id in counts
        ]
    )


async def _authorize(
    session: AsyncSession,
    chat_id: UUID,
    message_id: UUID,
    user_id: UUID,
    *,
    place: bool,
) -> None:
    current = await require_membership(session, chat_id, user_id)
    peer = personal_peer(current, user_id) if place else None
    if peer is not None:
        await serialize_contact_pair(session, user_id, peer)
    # Match send/membership lock order without blocking the FK key-share
    # needed to write a message version during edit or delete.
    if (
        await session.scalar(
            select(Chat.id)
            .where(Chat.id == chat_id)
            .with_for_update(of=Chat, key_share=True)
        )
        is None
    ):
        raise ProblemError(NOT_FOUND)
    chat = await require_membership(session, chat_id, user_id)
    message = await locked_stored_message(session, message_id, chat_id=chat_id)
    if message is None or message.deleted_at is not None:
        raise ProblemError(NOT_FOUND)
    if peer is not None and not await can_contact(
        session,
        user_id,
        peer,
        linked=chat.listing_id is not None or chat.interaction_id is not None,
    ):
        raise ProblemError(CHAT_FORBIDDEN)


async def _authorize_replay(
    request: Request,
    chat_id: UUID,
    message_id: UUID,
    session: DbSession,
    principal: CurrentUser,
) -> None:
    # The platform caches a keyed 204 to prevent a delayed retry undoing a
    # newer choice, but cannot replay it to a departed or forbidden member.
    if replayed_response() is not None:
        await _authorize(
            session,
            chat_id,
            message_id,
            principal.user_id,
            place=request.method == "PUT",
        )


@router.put(_REACTION_PATH, status_code=204, dependencies=[Depends(_authorize_replay)])
async def put_message_reaction(
    chat_id: UUID,
    message_id: UUID,
    data: ChatReactionInput,
    session: DbSession,
    principal: CurrentUser,
) -> Response:
    """Set or replace your own reaction, without changing the message version."""
    user_id = principal.user_id
    await _authorize(session, chat_id, message_id, user_id, place=True)
    row = await session.get(ChatMessageReaction, (chat_id, message_id, user_id))
    if row is None:
        session.add(
            ChatMessageReaction(
                chat_id=chat_id,
                message_id=message_id,
                user_id=user_id,
                kind=data.kind.value,
            )
        )
    elif row.kind != data.kind.value:
        row.kind = data.kind.value
    return Response(status_code=204)


@router.delete(
    _REACTION_PATH, status_code=204, dependencies=[Depends(_authorize_replay)]
)
async def remove_message_reaction(
    chat_id: UUID, message_id: UUID, session: DbSession, principal: CurrentUser
) -> Response:
    """Remove your own reaction while you are a member, even if contact is blocked."""
    user_id = principal.user_id
    await _authorize(session, chat_id, message_id, user_id, place=False)
    row = await session.get(ChatMessageReaction, (chat_id, message_id, user_id))
    if row is not None:
        await session.delete(row)
    return Response(status_code=204)


@on_account_anonymized
async def erase_message_reactions(
    session: AsyncSession, event: AccountAnonymized
) -> None:
    # Anonymization keeps the User identity row; FK cascade alone is not enough.
    await session.execute(
        delete(ChatMessageReaction).where(ChatMessageReaction.user_id == event.user_id)
    )
