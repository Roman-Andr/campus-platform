"""Database-only reservation and draft cancellation for ordinary voice drafts.

The caller owns the transaction. No body, object I/O or upload lease work may
run while locks from this module are held. HTTP routes must authenticate their
principal separately and end the transaction before reading incoming audio.
"""

from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Literal
from uuid import UUID, uuid7

from sqlalchemy import ColumnElement, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.i18n import N_
from campus.core.outbox import add_message
from campus.core.web import ProblemError, ProblemType
from campus.core.web.problems import NOT_FOUND
from campus.modules.chat.models import Chat
from campus.modules.chat.service import require_membership
from campus.modules.chat.voice_pcm import VoicePcm
from campus.modules.files import CHAT_VOICE, File, expire_later

VOICE_RESERVATION_TTL = timedelta(minutes=10)
VOICE_PENDING_LIMIT = 6
VOICE_LEASE_RECORD_LIMIT = 24
VOICE_OWNER_PENDING_LIMIT = 12
VOICE_OWNER_LEASE_RECORD_LIMIT = 48
_CANCELLED = "voice_cancelled"
_ACTIVE = frozenset({"pending", "processing", "ready"})

VOICE_RESERVATION_INVALID = ProblemType(
    "chat_voice_invalid", 422, N_("Invalid voice message size.")
)
VOICE_RESERVATION_CONFLICT = ProblemType(
    "chat_voice_conflict", 409, N_("This voice upload is no longer available.")
)
VOICE_RESERVATION_LIMIT = ProblemType(
    "chat_voice_upload_limit", 429, N_("Too many unfinished voice uploads.")
)


@dataclass(frozen=True, slots=True)
class VoiceReservation:
    id: UUID
    size_bytes: int
    expires_at: datetime
    state: Literal["pending", "ready"]


async def _lock_active_chat(
    session: AsyncSession,
    chat_id: UUID,
    owner_id: UUID,
    *,
    reserve_owner_budget: bool = False,
) -> None:
    await require_membership(session, chat_id, owner_id)
    if reserve_owner_budget:
        # All voice reservations take owner -> chat -> file. A second chat
        # must not allocate against this owner's old cross-chat snapshot.
        await session.execute(
            select(
                func.pg_advisory_xact_lock(
                    func.hashtextextended(f"chat-voice:{owner_id}", 0)
                )
            )
        )
    locked = await session.scalar(
        select(Chat.id)
        .where(Chat.id == chat_id)
        .with_for_update(of=Chat, key_share=True)
    )
    if locked is None:
        raise ProblemError(NOT_FOUND)
    # A leave may have committed while this statement waited for the chat.
    await require_membership(session, chat_id, owner_id)


def _scope(chat_id: UUID, owner_id: UUID) -> tuple[ColumnElement[bool], ...]:
    return (
        File.chat_id == chat_id,
        File.owner_id == owner_id,
        File.purpose == CHAT_VOICE,
    )


async def _locked_file(
    session: AsyncSession, chat_id: UUID, owner_id: UUID, selector: ColumnElement[bool]
) -> File | None:
    return await session.scalar(
        select(File)
        .where(*_scope(chat_id, owner_id), selector)
        .with_for_update(of=File)
        .execution_options(populate_existing=True)
    )


def _receipt(file: File) -> VoiceReservation:
    if (
        file.message_id is not None
        or file.status not in ("pending", "ready")
        or file.upload_expires_at <= clock.now()
        or file.expires_at <= clock.now()
    ):
        raise ProblemError(VOICE_RESERVATION_CONFLICT)
    return VoiceReservation(
        id=file.id,
        size_bytes=file.size,
        expires_at=file.upload_expires_at,
        state="ready" if file.status == "ready" else "pending",
    )


async def _admit(
    session: AsyncSession,
    scope: ColumnElement[bool],
    now: datetime,
    *,
    pending_limit: int,
    record_limit: int,
) -> None:
    records = (
        await session.scalars(
            select(File.status)
            .where(
                scope,
                File.purpose == CHAT_VOICE,
                File.message_id.is_(None),
                File.upload_expires_at > now,
            )
            .limit(record_limit)
        )
    ).all()
    if len(records) >= record_limit or (
        sum(status in _ACTIVE for status in records) >= pending_limit
    ):
        raise ProblemError(VOICE_RESERVATION_LIMIT)


async def reserve_chat_voice(
    session: AsyncSession,
    *,
    chat_id: UUID,
    owner_id: UUID,
    request_key: UUID,
    size: int,
) -> VoiceReservation:
    """Admit one current chat lease; a repeat can never refresh its deadline."""
    try:
        pcm = VoicePcm(size)
    except ValueError as error:
        raise ProblemError(VOICE_RESERVATION_INVALID) from error

    await _lock_active_chat(session, chat_id, owner_id, reserve_owner_budget=True)
    file = await _locked_file(
        session, chat_id, owner_id, File.voice_request_key == request_key
    )
    if file is not None:
        if file.size != pcm.byte_length:
            raise ProblemError(VOICE_RESERVATION_CONFLICT)
        return _receipt(file)

    now = clock.now()
    await _admit(
        session,
        File.chat_id == chat_id,
        now,
        pending_limit=VOICE_PENDING_LIMIT,
        record_limit=VOICE_LEASE_RECORD_LIMIT,
    )
    await _admit(
        session,
        File.owner_id == owner_id,
        now,
        pending_limit=VOICE_OWNER_PENDING_LIMIT,
        record_limit=VOICE_OWNER_LEASE_RECORD_LIMIT,
    )

    voice_id = uuid7()
    deadline = now + VOICE_RESERVATION_TTL
    file = File(
        id=voice_id,
        owner_id=owner_id,
        chat_id=chat_id,
        purpose=CHAT_VOICE,
        key=f"chat-voice/{voice_id}/raw.pcm",
        status="pending",
        size=pcm.byte_length,
        voice_request_key=request_key,
        upload_expires_at=deadline,
        expires_at=deadline,
    )
    session.add(file)
    await session.flush()
    await expire_later(session, file)
    return _receipt(file)


async def cancel_chat_voice(
    session: AsyncSession, *, chat_id: UUID, owner_id: UUID, voice_id: UUID
) -> None:
    """Make the caller's unlinked draft inaccessible and retire any raw bytes.

    Reuse the reservation's file lock so upload or attach cannot overtake
    cancellation. Keep the key tombstone until its original expiry.
    """
    await _lock_active_chat(session, chat_id, owner_id)
    file = await _locked_file(session, chat_id, owner_id, File.id == voice_id)
    if file is None:
        raise ProblemError(NOT_FOUND)
    if file.message_id is not None:
        raise ProblemError(VOICE_RESERVATION_CONFLICT)
    if file.status == "rejected" and file.rejection_reason == _CANCELLED:
        return
    if file.status not in ("pending", "ready"):
        raise ProblemError(VOICE_RESERVATION_CONFLICT)
    file.status = "rejected"
    file.rejection_reason = _CANCELLED
    add_message(session, "files.cancel_chat_voice", {"file_id": str(file.id)})
    await session.flush()
