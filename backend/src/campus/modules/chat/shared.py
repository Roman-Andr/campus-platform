"""Bounded read-only Media/Links/Files projection for retained ordinary chats.

Mounted below the existing authenticated ordinary-chat prefix.
"""

import hashlib
import hmac
from collections import defaultdict
from typing import Annotated, Literal
from unicodedata import normalize
from uuid import UUID

from fastapi import Query, Request, Response
from pydantic import BaseModel, Field
from sqlalchemy import ColumnElement, Exists, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Settings
from campus.core.web import CurrentUser, DbSession, Page, PageQuery, api_router
from campus.core.web.pagination import INVALID_CURSOR, PageParams, cursor_key
from campus.core.web.problems import ProblemError
from campus.modules.chat.documents import ChatDocumentOutput
from campus.modules.chat.models import Chat, ChatMember, ChatMessageHistory
from campus.modules.chat.service import CHAT_SEARCH_INVALID, require_membership
from campus.modules.chat.shared_links import display_chat_links
from campus.modules.files import CHAT_DOCUMENT, File

router = api_router(tags=["Chats"])

type SharedSection = Literal["media", "links", "files"]
_MAX_SCAN = 100
_MAX_SEQUENCE = (1 << 63) - 1
_MAX_SEQUENCE_DIGITS = len(str(_MAX_SEQUENCE))
_MAC_TOKEN_TAIL = 1 + hashlib.sha256().digest_size * 2


class ChatSharedMessage(BaseModel):
    chat_id: UUID
    message_id: UUID
    sequence: int
    photo_ids: list[UUID]
    link_labels: list[str]
    documents: list[ChatDocumentOutput] = Field(default_factory=list)


def _window_token(key: bytes, context: str, upper: int) -> str:
    stamp = hmac.new(key, f"{context}:{upper}".encode(), hashlib.sha256).hexdigest()
    return f"{upper}.{stamp}"


def _window_upper(key: bytes, context: str, token: str) -> int:
    digits, sep, _ = token.partition(".")
    if not sep or not 1 <= len(digits) <= _MAX_SEQUENCE_DIGITS or not digits.isascii():
        raise ProblemError(INVALID_CURSOR)
    if (
        not digits.isdigit()
        or len(token) != len(digits) + _MAC_TOKEN_TAIL
        or not token.isascii()
    ):
        raise ProblemError(INVALID_CURSOR)
    upper = int(digits)
    if not 0 < upper <= _MAX_SEQUENCE or not hmac.compare_digest(
        token, _window_token(key, context, upper)
    ):
        raise ProblemError(INVALID_CURSOR)
    return upper


def _member(chat_id: UUID, user_id: UUID) -> Exists:
    return (
        select(ChatMember.chat_id)
        .where(
            ChatMember.chat_id == chat_id,
            ChatMember.user_id == user_id,
            ChatMember.left_at.is_(None),
        )
        .exists()
    )


async def _shared_documents(
    session: AsyncSession,
    chat_id: UUID,
    filters: tuple[ColumnElement[bool], ...],
    needle: str,
) -> list[ChatSharedMessage]:
    history = ChatMessageHistory
    rows = await session.execute(
        select(
            history.id,
            history.sequence,
            File.id,
            File.document_name,
            File.document_media_type,
            File.size,
        )
        .select_from(history)
        .join(File, (File.message_id == history.id) & (File.chat_id == chat_id))
        .where(
            *filters,
            File.purpose == CHAT_DOCUMENT,
            File.status == "ready",
            File.message_position.is_not(None),
        )
        .order_by(
            history.sequence.desc(), history.id.desc(), File.message_position, File.id
        )
    )
    documents: dict[tuple[UUID, int], list[ChatDocumentOutput]] = defaultdict(list)
    for message_id, sequence, document_id, name, media_type, size in rows:
        if (
            name is None
            or media_type is None
            or needle not in normalize("NFC", name.casefold())
        ):
            continue
        documents[message_id, sequence].append(
            ChatDocumentOutput(
                id=document_id, name=name, media_type=media_type, size_bytes=size
            )
        )
    return [
        ChatSharedMessage(
            chat_id=chat_id,
            message_id=message_id,
            sequence=sequence,
            photo_ids=[],
            link_labels=[],
            documents=entries,
        )
        for (message_id, sequence), entries in documents.items()
    ]


async def shared_page(  # noqa: PLR0913 - scope, section, and paging
    session: AsyncSession,
    settings: Settings,
    *,
    chat_id: UUID,
    user_id: UUID,
    section: SharedSection,
    page: PageParams,
    q: str,
) -> Page[ChatSharedMessage]:
    chat: Chat = await require_membership(session, chat_id, user_id)
    if len(q) > settings.chat_search_query_max_length:
        raise ProblemError(
            CHAT_SEARCH_INVALID,
            max_length=settings.chat_search_query_max_length,
        )
    needle = q.strip().casefold()
    if section == "files":
        needle = normalize("NFC", needle)
    query_digest = hashlib.sha256(needle.encode()).hexdigest()
    key = cursor_key(settings)
    context = f"chat-shared-v1:{user_id}:{chat_id}:{section}:{query_digest}"
    upper = (
        chat.last_sequence
        if page.cursor is None
        else _window_upper(key, context, page.cursor)
    )
    if upper == 0:
        return Page(items=[], next_page=None)
    # The bound is a numeric chat window, not a deleted row's UUID or
    # existence. Even a range containing only gaps/tombstones advances.
    lower = max(0, upper - min(page.size, _MAX_SCAN))
    history = ChatMessageHistory
    filters = (
        history.chat_id == chat_id,
        history.deleted_at.is_(None),
        history.sequence <= upper,
        history.sequence > lower,
        _member(chat_id, user_id),
    )
    items: list[ChatSharedMessage] = []
    if section == "links":
        rows = await session.execute(
            select(history.id, history.sequence, history.text)
            .where(*filters)
            .order_by(history.sequence.desc(), history.id.desc())
        )
        for message_id, sequence, text in rows:
            labels = display_chat_links(text, needle)
            if labels:
                items.append(
                    ChatSharedMessage(
                        chat_id=chat_id,
                        message_id=message_id,
                        sequence=sequence,
                        photo_ids=[],
                        link_labels=list(labels),
                    )
                )
    elif section == "media":
        media = await session.execute(
            select(history.id, history.sequence, history.text, File.id)
            .select_from(history)
            .join(File, (File.message_id == history.id) & (File.chat_id == chat_id))
            .where(
                *filters,
                File.purpose == "chat_photo",
                File.status == "ready",
                File.message_position.is_not(None),
            )
            .order_by(
                history.sequence.desc(),
                history.id.desc(),
                File.message_position,
                File.id,
            )
        )
        photos: dict[tuple[UUID, int], list[UUID]] = defaultdict(list)
        for message_id, sequence, text, file_id in media:
            # Attached photo lifecycle is controlled by message retention;
            # the staging/upload expiry is not a new read access rule.
            if needle in text.casefold():
                photos[message_id, sequence].append(file_id)
        items.extend(
            ChatSharedMessage(
                chat_id=chat_id,
                message_id=message_id,
                sequence=sequence,
                photo_ids=ids,
                link_labels=[],
            )
            for (message_id, sequence), ids in photos.items()
        )
    else:
        items = await _shared_documents(session, chat_id, filters, needle)
    if not items:
        # If a leave wins between the initial gate and reading the bounded
        # range, the data predicate suppresses rows; report the same 404.
        await require_membership(session, chat_id, user_id)
    return Page(
        items=items,
        next_page=_window_token(key, context, lower) if lower else None,
    )


@router.get("/{chat_id}/shared/{section}")
async def list_chat_shared(  # noqa: PLR0913, PLR0917 - paging and authenticated scope
    chat_id: UUID,
    section: SharedSection,
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    *,
    page: PageQuery,
    q: Annotated[
        str,
        Query(
            description="Search media captions, displayed links or attached filenames."
        ),
    ] = "",
) -> Page[ChatSharedMessage]:
    """List current chat media, inert URL text or file metadata by source message.

    Items may be empty despite a continuation when no row in that scan
    window matched. File bytes and external previews are not included.
    """
    response.headers["Cache-Control"] = "private, no-store"
    return await shared_page(
        session,
        request.app.state.settings,
        chat_id=chat_id,
        user_id=principal.user_id,
        section=section,
        page=page,
        q=q,
    )
