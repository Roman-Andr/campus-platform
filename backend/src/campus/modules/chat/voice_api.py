"""Private ordinary-chat PCM transfers. Include only with complete voice custody."""

import asyncio
from collections.abc import Callable, Coroutine
from typing import Annotated, Any, Literal
from uuid import UUID

from anyio import CapacityLimiter, WouldBlock
from botocore.exceptions import BotoCoreError, ClientError
from fastapi import APIRouter, Header, Request, Response
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import and_, select
from sqlalchemy.ext.asyncio import AsyncSession
from starlette.requests import ClientDisconnect
from starlette.responses import StreamingResponse
from starlette.types import Receive, Scope, Send

from campus.core import clock
from campus.core.i18n import N_
from campus.core.storage import Storage, storage_io
from campus.core.web import (
    CurrentUser,
    DbSession,
    Instant,
    Problem,
    ProblemError,
    ProblemType,
)
from campus.core.web.auth import Principal
from campus.core.web.problems import NOT_FOUND
from campus.core.web.routing import IDEMPOTENCY_KEY_HEADER, ApiRoute
from campus.modules.chat.models import ChatMember, ChatMessageHistory
from campus.modules.chat.private_media import reauthorize, release_read_preflight
from campus.modules.chat.service import require_membership
from campus.modules.chat.voice_ingress import (
    InvalidVoicePcmError,
    VoicePcmDeadlineError,
    read_voice_pcm,
)
from campus.modules.chat.voice_pcm import PCM_MAX_BYTES, VoicePcm
from campus.modules.chat.voice_playback import (
    VerifiedVoicePlayback,
    VoicePlaybackIntegrityError,
    VoicePlaybackSource,
    read_verified_voice,
)
from campus.modules.chat.voice_reservations import (
    VOICE_RESERVATION_CONFLICT,
    VOICE_RESERVATION_INVALID,
    _lock_active_chat,
    cancel_chat_voice,
    reserve_chat_voice,
)
from campus.modules.files import CHAT_VOICE, File

_UPLOAD_PATH = "/{chat_id}/voice-uploads"
_READ_PATH = "/{chat_id}/messages/{message_id}/voice/{voice_id}/content"
_PRIVATE = {"Cache-Control": "private, no-store"}
_BODY_TIMEOUT = 90
_RESPONSE_TIMEOUT = 30
_AUDIO_WAV = "audio/wav"
_RAW = "application/octet-stream"
_VOICE_IO = CapacityLimiter(3)

UNSUPPORTED_TYPE = ProblemType(
    "chat_voice_type", 415, N_("Unsupported voice message type.")
)
VOICE_UNAVAILABLE = ProblemType(
    "chat_voice_unavailable", 502, N_("Voice message temporarily unavailable.")
)
VOICE_BUSY = ProblemType(
    "chat_voice_busy", 429, N_("Voice messages are temporarily busy.")
)


class _VoiceLease:
    def __init__(self) -> None:
        self._held = False
        try:
            _VOICE_IO.acquire_on_behalf_of_nowait(self)
        except WouldBlock as exc:
            raise ProblemError(VOICE_BUSY) from exc
        self._held = True

    def release(self) -> None:
        if self._held:
            self._held = False
            _VOICE_IO.release_on_behalf_of(self)


async def _voice_idempotency_header(
    key: Annotated[
        UUID,
        Header(
            alias=IDEMPOTENCY_KEY_HEADER,
            description=(
                "Unique per operation. Voice transfers use bounded draft or request"
                " semantics and do not cache the response."
            ),
        ),
    ],
) -> None:
    del key


class VoiceMediaRoute(ApiRoute):
    # Request UUID is mandatory. PUT consumes a bounded stream; reserve and
    # cancel use their own row semantics. Never cache private audio responses.
    stores_mutation_response = False
    idempotency_header = staticmethod(_voice_idempotency_header)

    def get_route_handler(self) -> Callable[[Request], Coroutine[Any, Any, Response]]:
        original = super().get_route_handler()

        async def handle(request: Request) -> Response:
            try:
                return await original(request)
            except BaseException:
                # If a transaction fails before returning the response, its
                # streaming __call__ won't get a chance to release the lease.
                lease = getattr(request.state, "voice_playback_lease", None)
                if isinstance(lease, _VoiceLease):
                    lease.release()
                raise

        return handle


voice_router = APIRouter(route_class=VoiceMediaRoute, tags=["Chats"])


class VoiceDeclaration(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)
    size_bytes: int = Field(gt=0, le=PCM_MAX_BYTES)


class VoiceReceipt(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    size_bytes: int
    state: Literal["pending", "ready"]
    expires_at: Instant


@voice_router.post(
    _UPLOAD_PATH,
    status_code=201,
    responses={
        404: {"model": Problem},
        409: {"model": Problem},
        429: {"model": Problem},
    },
)
async def reserve_chat_voice_upload(  # noqa: PLR0913 - HTTP path and context
    *,
    chat_id: UUID,
    body: VoiceDeclaration,
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
) -> VoiceReceipt:
    response.headers.update(_PRIVATE)
    key: UUID = request.state.idempotency_key
    receipt = await reserve_chat_voice(
        session,
        chat_id=chat_id,
        owner_id=principal.user_id,
        request_key=key,
        size=body.size_bytes,
    )
    return VoiceReceipt.model_validate(receipt)


@voice_router.delete(
    _UPLOAD_PATH + "/{voice_id}",
    status_code=204,
    responses={404: {"model": Problem}, 409: {"model": Problem}},
)
async def cancel_chat_voice_upload(
    chat_id: UUID, voice_id: UUID, session: DbSession, principal: CurrentUser
) -> Response:
    await cancel_chat_voice(
        session, chat_id=chat_id, owner_id=principal.user_id, voice_id=voice_id
    )
    return Response(status_code=204, headers=_PRIVATE)


async def _staged_file(
    session: AsyncSession,
    *,
    chat_id: UUID,
    voice_id: UUID,
    owner_id: UUID,
    lock: bool,
) -> File:
    query = (
        select(File)
        .where(
            File.id == voice_id,
            File.chat_id == chat_id,
            File.owner_id == owner_id,
            File.purpose == CHAT_VOICE,
        )
        .execution_options(populate_existing=True)
    )
    if lock:
        query = query.with_for_update(of=File)
    file = await session.scalar(query)
    if file is None:
        raise ProblemError(NOT_FOUND)
    if (
        file.status not in ("pending", "ready")
        or file.message_id is not None
        or file.upload_expires_at <= clock.now()
        or file.expires_at <= clock.now()
    ):
        raise ProblemError(VOICE_RESERVATION_CONFLICT)
    return file


def _exact_upload_headers(request: Request, expected_size: int) -> None:
    media = request.headers.get("content-type", "").strip().lower()
    encoding = request.headers.get("content-encoding", "").strip().lower()
    if media != _RAW or encoding not in ("", "identity"):
        raise ProblemError(UNSUPPORTED_TYPE)
    length = request.headers.get("content-length")
    if length is not None and (
        not length.isascii()
        or not length.isdigit()
        or len(length) > len(str(PCM_MAX_BYTES))
        or int(length) != expected_size
    ):
        raise ProblemError(VOICE_RESERVATION_INVALID)


@voice_router.put(
    _UPLOAD_PATH + "/{voice_id}/content",
    openapi_extra={
        "requestBody": {
            "required": True,
            "content": {_RAW: {"schema": {"type": "string", "format": "binary"}}},
        },
    },
    responses={
        404: {"model": Problem},
        409: {"model": Problem},
        415: {"model": Problem},
        422: {"model": Problem},
        429: {"model": Problem},
        502: {"model": Problem},
    },
)
async def put_chat_voice_content(  # noqa: PLR0913 - HTTP path and context
    *,
    chat_id: UUID,
    voice_id: UUID,
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
) -> VoiceReceipt:
    response.headers.update(_PRIVATE)
    user_id = principal.user_id
    await require_membership(session, chat_id, user_id)
    file = await _staged_file(
        session, chat_id=chat_id, voice_id=voice_id, owner_id=user_id, lock=False
    )
    expected = file.key, file.size
    _exact_upload_headers(request, expected[1])
    await release_read_preflight(request, session)
    lease = _VoiceLease()
    try:
        try:
            body, digest = await read_voice_pcm(
                request.stream(),
                expected_size=expected[1],
                deadline=asyncio.get_running_loop().time() + _BODY_TIMEOUT,
            )
        except (InvalidVoicePcmError, VoicePcmDeadlineError, ClientDisconnect) as exc:
            raise ProblemError(VOICE_RESERVATION_INVALID) from exc
        await reauthorize(request, session, principal)
        await _lock_active_chat(session, chat_id, user_id)
        file = await _staged_file(
            session, chat_id=chat_id, voice_id=voice_id, owner_id=user_id, lock=True
        )
        if (file.key, file.size) != expected:
            raise ProblemError(VOICE_RESERVATION_CONFLICT)
        if file.status == "ready":
            if file.voice_digest != digest:
                raise ProblemError(VOICE_RESERVATION_CONFLICT)
        else:
            # Keep the final locked write bounded, like document staging. The
            # slow incoming body is already collected without a DB lease.
            try:
                storage = Storage(request.app.state.settings)
                await storage_io(storage.write_chat_voice, file.key, body)
            except BotoCoreError, ClientError, RuntimeError:
                raise ProblemError(VOICE_UNAVAILABLE) from None
            file.voice_digest = digest
            file.status = "ready"
        return VoiceReceipt(
            id=file.id,
            size_bytes=file.size,
            state="ready",
            expires_at=file.upload_expires_at,
        )
    finally:
        lease.release()


async def require_readable_voice(
    session: AsyncSession,
    *,
    chat_id: UUID,
    message_id: UUID,
    voice_id: UUID,
    principal: Principal,
) -> VoicePlaybackSource:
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
            File.id == voice_id,
            File.chat_id == chat_id,
            File.message_id == message_id,
            File.purpose == CHAT_VOICE,
            File.status == "ready",
            ChatMessageHistory.has_voice.is_(True),
            ChatMessageHistory.deleted_at.is_(None),
            ChatMember.user_id == principal.user_id,
            ChatMember.left_at.is_(None),
        )
        .execution_options(populate_existing=True)
    )
    if file is None or file.voice_digest is None:
        raise ProblemError(NOT_FOUND)
    return VoicePlaybackSource(
        session_id=principal.session_id,
        chat_id=chat_id,
        message_id=message_id,
        file_id=voice_id,
        object_key=file.key,
        pcm=VoicePcm(file.size),
        digest=file.voice_digest,
    )


def _voice_headers(length: int) -> dict[str, str]:
    return {
        "Cache-Control": "private, no-store, no-transform",
        "Content-Length": str(length),
        "X-Content-Type-Options": "nosniff",
    }


class _VoiceResponse(StreamingResponse):
    def __init__(self, playable: VerifiedVoicePlayback, lease: _VoiceLease) -> None:
        super().__init__(
            iter((playable.header, playable.audio)),
            media_type=_AUDIO_WAV,
            headers=_voice_headers(playable.content_length),
        )
        self._lease = lease

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        try:
            # Propagate a deadline as transport failure so a partly sent WAV
            # cannot be mistaken for a normal complete response.
            async with asyncio.timeout(_RESPONSE_TIMEOUT):
                await super().__call__(scope, receive, send)
        finally:
            self._lease.release()


@voice_router.head(
    _READ_PATH,
    response_class=Response,
    responses={404: {"model": Problem}},
)
async def head_chat_voice(
    chat_id: UUID,
    message_id: UUID,
    voice_id: UUID,
    session: DbSession,
    principal: CurrentUser,
) -> Response:
    grant = await require_readable_voice(
        session,
        chat_id=chat_id,
        message_id=message_id,
        voice_id=voice_id,
        principal=principal,
    )
    return Response(
        media_type=_AUDIO_WAV, headers=_voice_headers(grant.pcm.wav_byte_length)
    )


@voice_router.get(
    _READ_PATH,
    response_class=Response,
    responses={
        404: {"model": Problem},
        429: {"model": Problem},
        502: {"model": Problem},
        200: {
            "content": {_AUDIO_WAV: {"schema": {"type": "string", "format": "binary"}}}
        },
    },
)
async def download_chat_voice(  # noqa: PLR0913 - HTTP path and context
    *,
    chat_id: UUID,
    message_id: UUID,
    voice_id: UUID,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
) -> Response:
    # Full bounded clip only; the dedicated player seeks locally. A Range
    # header does not change the response or bypass full payload verification.
    first = await require_readable_voice(
        session,
        chat_id=chat_id,
        message_id=message_id,
        voice_id=voice_id,
        principal=principal,
    )
    await release_read_preflight(request, session)
    lease = _VoiceLease()
    request.state.voice_playback_lease = lease
    used_first = False

    async def authorize() -> VoicePlaybackSource:
        nonlocal used_first
        if not used_first:
            used_first = True
            return first
        await reauthorize(request, session, principal)
        fresh = await require_readable_voice(
            session,
            chat_id=chat_id,
            message_id=message_id,
            voice_id=voice_id,
            principal=principal,
        )
        await release_read_preflight(request, session)
        return fresh

    async def read_version(grant: VoicePlaybackSource, max_bytes: int) -> bytes:
        storage = Storage(request.app.state.settings)
        size, etag = await storage_io(storage.object_metadata, grant.object_key)
        if size != max_bytes:
            raise VoicePlaybackIntegrityError("Stored voice length changed")
        return await storage_io(storage.read_version, grant.object_key, etag, max_bytes)

    try:
        playable = await read_verified_voice(authorize, read_version)
    except BotoCoreError, ClientError, RuntimeError, VoicePlaybackIntegrityError:
        raise ProblemError(VOICE_UNAVAILABLE) from None
    if playable is None:
        raise ProblemError(NOT_FOUND)
    return _VoiceResponse(playable, lease)
