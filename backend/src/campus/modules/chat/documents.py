"""Reservation and bounded private staging for ordinary chat documents."""

import asyncio
from collections.abc import Iterator
from contextlib import contextmanager
from hashlib import sha256
from typing import Annotated, Literal
from uuid import UUID, uuid4

from anyio import CapacityLimiter, WouldBlock
from botocore.exceptions import BotoCoreError, ClientError
from fastapi import APIRouter, Header, Request, Response
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import ColumnElement, and_, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.i18n import N_
from campus.core.outbox import add_message
from campus.core.storage import Storage, storage_io
from campus.core.web import (
    CurrentUser,
    DbSession,
    Instant,
    Problem,
    ProblemError,
    ProblemType,
)
from campus.core.web.auth import (
    MEMBER_ACTION,
    MEMBER_READ_OPERATION,
    UNAUTHORIZED,
    Principal,
    authenticate,
)
from campus.core.web.problems import NOT_FOUND
from campus.core.web.routing import (
    IDEMPOTENCY_KEY_HEADER,
    ApiRoute,
    check_account_gates,
)
from campus.modules.chat.document_validation import (
    DOCUMENT_MAX_BYTES,
    DocumentTooLargeError,
    InvalidDocumentError,
    UnsupportedDocumentError,
    document_headers,
    document_name,
    read_document,
)
from campus.modules.chat.models import Chat, ChatMember, ChatMessageHistory
from campus.modules.chat.service import require_membership
from campus.modules.files import CHAT_DOCUMENT, File, expire_later

_UPLOAD_SLOTS = CapacityLimiter(4)
_PENDING_LIMIT = 12
_BODY_TIMEOUT_SECONDS = 45

BAD_DOCUMENT = ProblemType("chat-document-invalid", 422, N_("Invalid chat document"))
TOO_LARGE = ProblemType("chat-document-too-large", 413, N_("Chat document too large"))
BAD_TYPE = ProblemType("chat-document-type", 415, N_("Unsupported chat document type"))
FILE_CONFLICT = ProblemType("chat-document-conflict", 409, N_("Chat document changed"))
TOO_MANY = ProblemType(
    "chat-document-upload-limit", 429, N_("Chat document upload limit")
)


class DocumentAllocationRoute(ApiRoute):
    # Persist the key against the owner/chat, not a generic response that
    # would survive losing membership in the chat.
    stores_mutation_response = False


class DocumentStreamRoute(ApiRoute):
    # Keep UUID validation, but never buffer the body for generic replay.
    # PUT uses the file ID and validated digest; DELETE is naturally idempotent.
    stores_mutation_response = False

    @staticmethod
    async def idempotency_header(
        key: Annotated[
            UUID,
            Header(
                alias=IDEMPOTENCY_KEY_HEADER,
                description=(
                    "Required mutation UUID. Retry the same upload ID and "
                    "bytes for PUT, or the same upload ID for DELETE."
                ),
            ),
        ],
    ) -> None:
        del key


allocation_router = APIRouter(route_class=DocumentAllocationRoute)
stream_router = APIRouter(route_class=DocumentStreamRoute)
_PATH = "/{chat_id}/document-uploads"
_PRIVATE = {"Cache-Control": "private, no-store"}


class DocumentDeclaration(BaseModel):
    model_config = ConfigDict(extra="forbid")
    name: str = Field(min_length=1, max_length=180)
    media_type: str
    size_bytes: int = Field(gt=0)


class ChatDocumentOutput(BaseModel):
    id: UUID
    name: str
    media_type: str
    size_bytes: int


def document_metadata(file: File) -> ChatDocumentOutput:
    if file.document_name is None or file.document_media_type is None:
        raise ProblemError(NOT_FOUND)
    return ChatDocumentOutput(
        id=file.id,
        name=file.document_name,
        media_type=file.document_media_type,
        size_bytes=file.size,
    )


class DocumentReceipt(BaseModel):
    id: UUID
    name: str
    media_type: str
    size_bytes: int
    state: Literal["pending", "ready"]
    expires_at: Instant


def _receipt(file: File) -> DocumentReceipt:
    if (
        file.document_name is None
        or file.document_media_type is None
        or file.status not in ("pending", "ready")
    ):
        raise ProblemError(FILE_CONFLICT)
    return DocumentReceipt(
        id=file.id,
        name=file.document_name,
        media_type=file.document_media_type,
        size_bytes=file.size,
        state="ready" if file.status == "ready" else "pending",
        expires_at=file.expires_at,
    )


async def _lock_member(session: AsyncSession, chat_id: UUID, user_id: UUID) -> None:
    await require_membership(session, chat_id, user_id)
    if (
        await session.scalar(
            select(Chat.id).where(Chat.id == chat_id).with_for_update()
        )
        is None
    ):
        raise ProblemError(NOT_FOUND)
    # Fresh statement after any wait on the chat row lock.
    await require_membership(session, chat_id, user_id)


def _scope(chat_id: UUID, user_id: UUID) -> tuple[ColumnElement[bool], ...]:
    return (
        File.chat_id == chat_id,
        File.owner_id == user_id,
        File.purpose == CHAT_DOCUMENT,
    )


async def _upload(
    session: AsyncSession,
    chat_id: UUID,
    user_id: UUID,
    document_id: UUID,
    *,
    lock: bool = False,
) -> File:
    query = select(File).where(File.id == document_id, *_scope(chat_id, user_id))
    file = await session.scalar(
        query.with_for_update().execution_options(populate_existing=True)
        if lock
        else query
    )
    if file is None:
        raise ProblemError(NOT_FOUND)
    return file


def _writable(file: File) -> None:
    if (
        file.expires_at <= clock.now()
        or file.message_id is not None
        or file.status not in ("pending", "ready")
    ):
        raise ProblemError(FILE_CONFLICT)


@allocation_router.post(
    _PATH, status_code=201, responses={413: {"model": Problem}, 415: {"model": Problem}}
)
async def reserve_chat_document(  # noqa: PLR0913 - HTTP path, body and context
    *,
    chat_id: UUID,
    body: DocumentDeclaration,
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
) -> DocumentReceipt:
    response.headers.update(_PRIVATE)
    try:
        checked_name = document_name(body.name, body.media_type)
    except UnsupportedDocumentError as exc:
        raise ProblemError(BAD_TYPE) from exc
    except InvalidDocumentError as exc:
        raise ProblemError(BAD_DOCUMENT) from exc
    if body.size_bytes > DOCUMENT_MAX_BYTES:
        raise ProblemError(TOO_LARGE)
    owner_id = principal.user_id
    await _lock_member(session, chat_id, owner_id)
    # Per-owner budget across all chats. Allocation never locks another chat.
    await session.execute(
        select(
            func.pg_advisory_xact_lock(
                func.hashtextextended(f"chat-documents:{owner_id}", 0)
            )
        )
    )
    key: UUID = request.state.idempotency_key
    file = await session.scalar(
        select(File).where(*_scope(chat_id, owner_id), File.document_request_key == key)
    )
    if file is not None:
        if (file.document_name, file.document_media_type, file.size) != (
            checked_name,
            body.media_type,
            body.size_bytes,
        ):
            raise ProblemError(FILE_CONFLICT)
        _writable(file)
        return _receipt(file)

    now = clock.now()
    occupied = await session.scalars(
        select(File.id)
        .where(
            File.owner_id == owner_id,
            File.purpose == CHAT_DOCUMENT,
            File.status.in_(("pending", "ready")),
            File.message_id.is_(None),
            File.expires_at > now,
        )
        .limit(_PENDING_LIMIT)
    )
    if len(occupied.all()) >= _PENDING_LIMIT:
        raise ProblemError(TOO_MANY)
    expires_at = now + request.app.state.settings.photo_unattached_ttl
    file = File(
        owner_id=owner_id,
        chat_id=chat_id,
        purpose=CHAT_DOCUMENT,
        key=f"documents/{uuid4()}",
        status="pending",
        size=body.size_bytes,
        document_name=checked_name,
        document_media_type=body.media_type,
        document_request_key=key,
        upload_expires_at=expires_at,
        expires_at=expires_at,
    )
    session.add(file)
    await session.flush()
    await expire_later(session, file)
    return _receipt(file)


@contextmanager
def _admit_upload() -> Iterator[None]:
    try:
        _UPLOAD_SLOTS.acquire_nowait()
    except WouldBlock as exc:
        raise ProblemError(TOO_MANY) from exc
    try:
        yield
    finally:
        _UPLOAD_SLOTS.release()


async def _release_read_preflight(request: Request, session: AsyncSession) -> None:
    # These routes are not delegated operations. Refuse rather than touching
    # an enclosing member transaction if that is changed in the future.
    if MEMBER_ACTION in request.scope or MEMBER_READ_OPERATION in request.scope:
        raise ProblemError(NOT_FOUND)
    # ApiRoute has performed the account and consent SELECTs/advisory
    # locks; the handler has read only. End that transaction so neither
    # a slow client nor private object storage holds a database lease.
    await session.rollback()


async def _reauthorize(
    request: Request, session: AsyncSession, principal: Principal
) -> None:
    if await authenticate(request) != principal:
        raise ProblemError(UNAUTHORIZED, headers={"WWW-Authenticate": "Bearer"})
    await check_account_gates(request, session, principal)


def _immutable_file(file: File) -> tuple[str, int, str | None, str | None]:
    return file.key, file.size, file.document_name, file.document_media_type


async def _read_upload(
    request: Request, expected_size: int, media_type: str
) -> tuple[bytes, str]:
    try:
        async with asyncio.timeout(_BODY_TIMEOUT_SECONDS):
            return await read_document(
                request.stream(), expected_size=expected_size, media_type=media_type
            )
    except DocumentTooLargeError as exc:
        raise ProblemError(TOO_LARGE) from exc
    except (InvalidDocumentError, TimeoutError) as exc:
        raise ProblemError(BAD_DOCUMENT) from exc


@stream_router.put(
    _PATH + "/{document_id}/content",
    openapi_extra={
        "requestBody": {
            "required": True,
            "content": {
                media: {"schema": {"type": "string", "format": "binary"}}
                for media in ("application/pdf", "text/plain")
            },
        },
    },
    responses={
        413: {"model": Problem},
        415: {"model": Problem},
        422: {"model": Problem},
    },
)
async def put_chat_document_content(  # noqa: PLR0913 - HTTP path and context
    *,
    chat_id: UUID,
    document_id: UUID,
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
) -> DocumentReceipt:
    response.headers.update(_PRIVATE)
    user_id = principal.user_id
    await require_membership(session, chat_id, user_id)
    file = await _upload(session, chat_id, user_id, document_id)
    _writable(file)
    media_type = file.document_media_type
    if (
        media_type is None
        or request.headers.get("content-type", "").split(";", 1)[0].lower()
        != media_type
    ):
        raise ProblemError(BAD_TYPE)
    expected = _immutable_file(file)
    await _release_read_preflight(request, session)
    with _admit_upload():
        body, digest = await _read_upload(request, expected[1], media_type)
        await _reauthorize(request, session, principal)
        await _lock_member(session, chat_id, user_id)
        file = await _upload(session, chat_id, user_id, document_id, lock=True)
        _writable(file)
        if _immutable_file(file) != expected:
            raise ProblemError(FILE_CONFLICT)
        if file.status == "ready":
            if file.document_digest != digest:
                raise ProblemError(FILE_CONFLICT)
            return _receipt(file)
        await storage_io(
            Storage(request.app.state.settings).write_private_document,
            file.key,
            body,
            media_type,
        )
        file.document_digest = digest
        file.status = "ready"
        return _receipt(file)


@stream_router.delete(_PATH + "/{document_id}", status_code=204)
async def cancel_chat_document(
    chat_id: UUID, document_id: UUID, session: DbSession, principal: CurrentUser
) -> Response:
    user_id = principal.user_id
    await _lock_member(session, chat_id, user_id)
    file = await session.scalar(
        select(File)
        .where(
            File.id == document_id,
            File.chat_id == chat_id,
            File.purpose == CHAT_DOCUMENT,
        )
        .with_for_update()
    )
    if file is not None:
        if file.owner_id != user_id:
            raise ProblemError(NOT_FOUND)
        if file.message_id is not None:
            raise ProblemError(FILE_CONFLICT)
        if file.status != "rejected":
            file.status = "rejected"
            # Clean objects promptly; keep the idempotency tombstone.
            add_message(
                session, "files.cancel_chat_document", {"file_id": str(file.id)}
            )
    return Response(status_code=204, headers=_PRIVATE)


_DOWNLOAD_PATH = "/{chat_id}/messages/{message_id}/documents/{document_id}"
_DOWNLOAD_UNAVAILABLE = ProblemType(
    "chat-document-unavailable", 502, N_("Chat document temporarily unavailable")
)


async def _readable_attachment(
    session: AsyncSession,
    chat_id: UUID,
    message_id: UUID,
    document_id: UUID,
    user_id: UUID,
) -> File:
    file = await session.scalar(
        select(File)
        .join(
            ChatMessageHistory,
            and_(
                ChatMessageHistory.id == File.message_id,
                ChatMessageHistory.chat_id == File.chat_id,
            ),
        )
        .join(ChatMember, ChatMember.chat_id == File.chat_id)
        .where(
            File.chat_id == chat_id,
            File.message_id == message_id,
            File.id == document_id,
            File.purpose == CHAT_DOCUMENT,
            File.status == "ready",
            ChatMessageHistory.deleted_at.is_(None),
            ChatMember.user_id == user_id,
            ChatMember.left_at.is_(None),
        )
        .execution_options(populate_existing=True)
    )
    if file is None:
        raise ProblemError(NOT_FOUND)
    return file


def _download_response(file: File, body: bytes = b"") -> Response:
    metadata = document_metadata(file)
    return Response(
        body,
        media_type=metadata.media_type,
        headers=document_headers(
            metadata.name, metadata.media_type, metadata.size_bytes
        ),
    )


@stream_router.head(_DOWNLOAD_PATH, response_class=Response)
async def head_chat_document(
    chat_id: UUID,
    message_id: UUID,
    document_id: UUID,
    session: DbSession,
    principal: CurrentUser,
) -> Response:
    return _download_response(
        await _readable_attachment(
            session, chat_id, message_id, document_id, principal.user_id
        )
    )


@stream_router.get(
    _DOWNLOAD_PATH,
    response_class=Response,
    responses={
        502: {"model": Problem},
        200: {
            "content": {
                media: {"schema": {"type": "string", "format": "binary"}}
                for media in ("application/pdf", "text/plain")
            }
        },
    },
)
async def download_chat_document(  # noqa: PLR0913 - HTTP path and context
    *,
    chat_id: UUID,
    message_id: UUID,
    document_id: UUID,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
) -> Response:
    user_id = principal.user_id
    file = await _readable_attachment(
        session, chat_id, message_id, document_id, user_id
    )
    expected = _immutable_file(file)
    expected_digest = file.document_digest
    key, expected_size, _, _ = expected
    await _release_read_preflight(request, session)
    with _admit_upload():
        try:
            storage = Storage(request.app.state.settings)
            size, etag = await storage_io(storage.object_metadata, key)
            if size != expected_size or not 0 < size <= DOCUMENT_MAX_BYTES:
                raise ProblemError(_DOWNLOAD_UNAVAILABLE)
            data = await storage_io(storage.read_version, key, etag, size)
        except BotoCoreError, ClientError, RuntimeError:
            raise ProblemError(_DOWNLOAD_UNAVAILABLE) from None
        if len(data) != expected_size or sha256(data).hexdigest() != expected_digest:
            raise ProblemError(_DOWNLOAD_UNAVAILABLE)
        # Membership, attachment and message may have changed during the read.
        await _reauthorize(request, session, principal)
        file = await _readable_attachment(
            session, chat_id, message_id, document_id, user_id
        )
        if _immutable_file(file) != expected or file.document_digest != expected_digest:
            raise ProblemError(NOT_FOUND)
        return _download_response(file, data)
