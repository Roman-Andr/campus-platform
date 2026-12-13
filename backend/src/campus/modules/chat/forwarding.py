"""Explicit, owner-scoped preview and confirmation of plain-text chat forwarding."""

import hashlib
import hmac
import re
from datetime import datetime, timedelta
from unicodedata import category, normalize
from uuid import UUID

from fastapi import APIRouter, Depends, Request, Response
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.web import (
    CurrentUser,
    DbSession,
    Instant,
    ProblemError,
    ProblemType,
    api_router,
)
from campus.core.web.auth import Principal
from campus.core.web.pagination import cursor_key
from campus.core.web.problems import NOT_FOUND
from campus.core.web.routing import ApiRoute, replayed_response
from campus.modules.chat.models import (
    ChatMessage,
    ChatMessageArchive,
    ChatMessageHistory,
)
from campus.modules.chat.service import (
    require_membership,
    require_send_destination,
    store_authorized_message,
)
from campus.modules.files import File

router = api_router(tags=["Chats"])
_TTL = timedelta(minutes=5)
_MAX_EXPIRY_DIGITS = 13
_MAC_HEX_LENGTH = hashlib.sha256().digest_size * 2
_URL = re.compile(
    r"(?i)(?://|\b[a-z][a-z0-9+.-]*:|/api/v\d+/|"
    r"(?:[\w-]+\.)+[^\W\d_]{2,})"
)
UNSUPPORTED = ProblemType(
    "chat_forward_unsupported",
    422,
    N_("Only plain text without links, quotes or attachments can be forwarded."),
)
STALE = ProblemType("chat_forward_stale", 409, N_("Open a new forwarding preview."))


class _PreviewRoute(ApiRoute):
    # Keep the required request key, but never store or replay the source
    # text/proof. Every preview request must authorize against current data.
    stores_mutation_response = False


preview_router = APIRouter(route_class=_PreviewRoute, tags=["Chats"])


class ForwardSource(BaseModel):
    model_config = ConfigDict(extra="forbid")

    source_chat_id: UUID
    source_message_id: UUID


class ForwardConfirm(ForwardSource):
    proof: str = Field(min_length=65, max_length=90)
    client_id: UUID


class ChatForwardPreview(BaseModel):
    text: str
    proof: str
    expires_at: Instant


class ChatForwardReceipt(BaseModel):
    id: UUID
    chat_id: UUID
    sequence: int


def _digest(secret: bytes, *parts: object) -> str:
    return hmac.new(
        secret, ":".join(map(str, parts)).encode(), hashlib.sha256
    ).hexdigest()


def _source_stamp(  # noqa: PLR0913 - authenticate all forwarding scope
    settings: Settings,
    destination: UUID,
    source: ForwardSource,
    *,
    user: UUID,
    version: int,
    text: str,
) -> str:
    return _digest(
        cursor_key(settings),
        "ordinary-forward-source-v1",
        user,
        destination,
        source.source_chat_id,
        source.source_message_id,
        version,
        hashlib.sha256(text.encode()).hexdigest(),
    )


def _proof(settings: Settings, session: UUID, stamp: str, expiry: int) -> str:
    mac = _digest(
        cursor_key(settings), "ordinary-forward-preview-v1", session, stamp, expiry
    )
    return f"{expiry}.{mac}"


def _prove(settings: Settings, session: UUID, stamp: str, token: str) -> None:
    digits, separator, mac = token.partition(".")
    if (
        not separator
        or not digits.isascii()
        or not digits.isdigit()
        or len(digits) > _MAX_EXPIRY_DIGITS
    ):
        raise ProblemError(STALE)
    expiry = int(digits)
    if (
        len(mac) != _MAC_HEX_LENGTH
        or not mac.isascii()
        or expiry <= int(clock.now().timestamp())
        or not hmac.compare_digest(token, _proof(settings, session, stamp, expiry))
    ):
        raise ProblemError(STALE)


def _safe_text(text: str) -> bool:
    # Match common URLs and capability-like forms on normalized text without
    # altering the exact text sent. This is not a generic secret detector.
    normalized = normalize("NFKC", text)
    return (
        bool(text.strip())
        and not _URL.search(normalized)
        and not any(
            ch not in "\n\t" and category(ch) in {"Cc", "Cf"} for ch in normalized
        )
    )


async def _source(
    session: AsyncSession,
    source: ForwardSource,
    *,
    lock: bool,
) -> tuple[str, int]:
    models = (ChatMessage, ChatMessageArchive) if lock else (ChatMessageHistory,)
    row = None
    for model in models:
        query = select(
            model.text,
            model.version,
            model.reply_to_id,
            model.has_documents,
            model.has_voice,
        ).where(
            model.chat_id == source.source_chat_id,
            model.id == source.source_message_id,
            model.deleted_at.is_(None),
        )
        if lock:
            # A share lock stabilizes text without conflicting with FK key-share.
            query = query.with_for_update(read=True, of=model)
        row = (await session.execute(query)).one_or_none()
        if row is not None:
            break
    if row is None:
        raise ProblemError(NOT_FOUND)
    text, version, reply, has_documents, has_voice = row
    if has_documents or has_voice or reply is not None or not _safe_text(text):
        raise ProblemError(UNSUPPORTED)
    attachment = (
        await session.execute(
            select(File.id)
            .where(
                File.chat_id == source.source_chat_id,
                File.message_id == source.source_message_id,
            )
            .limit(1)
        )
    ).scalar_one_or_none()
    if attachment is not None:
        raise ProblemError(UNSUPPORTED)
    return text, version


@preview_router.post("/{chat_id}/forward-preview")
async def preview_chat_forward(  # noqa: PLR0913, PLR0917 - API dependencies
    chat_id: UUID,
    source: ForwardSource,
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
) -> ChatForwardPreview:
    """Return the exact eligible text and a short-lived proof, without storing it."""
    if chat_id == source.source_chat_id:
        raise ProblemError(UNSUPPORTED)
    user = principal.user_id
    await require_membership(session, source.source_chat_id, user)
    await require_send_destination(session, chat_id, user, lock=False)
    text, version = await _source(session, source, lock=False)
    # Do not return a preview after a leave racing with the first read.
    await require_membership(session, source.source_chat_id, user)
    await require_send_destination(session, chat_id, user, lock=False)
    settings: Settings = request.app.state.settings
    stamp = _source_stamp(
        settings, chat_id, source, user=user, version=version, text=text
    )
    expires: datetime = (clock.now() + _TTL).replace(microsecond=0)
    response.headers["Cache-Control"] = "private, no-store"
    return ChatForwardPreview(
        text=text,
        proof=_proof(settings, principal.session_id, stamp, int(expires.timestamp())),
        expires_at=expires,
    )


async def _confirm_source(
    session: AsyncSession,
    principal: Principal,
    settings: Settings,
    chat_id: UUID,
    source: ForwardConfirm,
) -> tuple[str, str]:
    if chat_id == source.source_chat_id:
        raise ProblemError(UNSUPPORTED)
    user = principal.user_id
    await require_membership(session, source.source_chat_id, user)
    await require_send_destination(
        session, chat_id, user, additional_chat=source.source_chat_id
    )
    await require_membership(session, source.source_chat_id, user)
    text, version = await _source(session, source, lock=True)
    stamp = _source_stamp(
        settings, chat_id, source, user=user, version=version, text=text
    )
    _prove(settings, principal.session_id, stamp, source.proof)
    return text, stamp


async def _authorize_replay(
    chat_id: UUID,
    source: ForwardConfirm,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
) -> None:
    if replayed_response() is not None:
        await _confirm_source(
            session, principal, request.app.state.settings, chat_id, source
        )


@router.post(
    "/{chat_id}/forwards",
    status_code=201,
    dependencies=[Depends(_authorize_replay)],
    responses={200: {"model": ChatForwardReceipt, "description": "Already delivered."}},
)
async def confirm_chat_forward(  # noqa: PLR0913, PLR0917 - API dependencies
    chat_id: UUID,
    source: ForwardConfirm,
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
) -> ChatForwardReceipt:
    """Send separate destination text once; retained delivery has no source relation."""
    settings: Settings = request.app.state.settings
    text, stamp = await _confirm_source(session, principal, settings, chat_id, source)
    message, created = await store_authorized_message(
        session,
        chat_id=chat_id,
        sender_id=principal.user_id,
        client_id=source.client_id,
        text=text,
        settings=settings,
        forward_fingerprint=stamp,
    )
    if not created:
        response.status_code = 200
    response.headers["Cache-Control"] = "private, no-store"
    return ChatForwardReceipt(
        id=message.id, chat_id=message.chat_id, sequence=message.sequence
    )
