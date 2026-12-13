"""Private assistant photo storage; never pass it to the model gateway."""

from collections.abc import Sequence
from datetime import datetime
from typing import TYPE_CHECKING
from uuid import UUID, uuid4

from pydantic import BaseModel
from sqlalchemy import Select, and_, or_, select
from sqlalchemy.dialects.postgresql import array
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Settings
from campus.core.storage import Storage, storage_io
from campus.core.web import Instant, ProblemError
from campus.core.web.auth import RATE_LIMITED
from campus.core.web.problems import NOT_FOUND
from campus.modules.ai.models import AssistantTurn

if TYPE_CHECKING:
    from campus.modules.files import File


class AssistantPhotoUpload(BaseModel):
    file_id: UUID
    url: str
    fields: dict[str, str]
    expires_at: Instant


class AssistantPhotoOutput(BaseModel):
    url: str
    preview_url: str
    expires_at: Instant


async def request_upload(
    session: AsyncSession, settings: Settings, user_id: UUID
) -> AssistantPhotoUpload:
    from campus.modules.files import ASSISTANT_PHOTO, File, expire_later  # noqa: PLC0415

    now = clock.now()
    await _check_upload_budget(session, settings, user_id, now)
    file = File(
        owner_id=user_id,
        purpose=ASSISTANT_PHOTO,
        key=f"photos/{uuid4()}",
        upload_expires_at=now + settings.photo_upload_ttl,
        expires_at=now + max(settings.photo_upload_ttl, settings.photo_unattached_ttl),
    )
    session.add(file)
    await session.flush()
    post = await storage_io(Storage(settings).upload, file.key + "/source")
    await expire_later(session, file)
    return AssistantPhotoUpload(
        file_id=file.id,
        url=post["url"],
        fields=post["fields"],
        expires_at=file.upload_expires_at,
    )


def owned_photos(user_id: UUID) -> Select[File]:
    from campus.modules.files import ASSISTANT_PHOTO, File  # noqa: PLC0415

    return select(File).where(File.owner_id == user_id, File.purpose == ASSISTANT_PHOTO)


def _retained_photo_turns(
    user_id: UUID,
    settings: Settings,
    conversation_id: UUID | None,
    now: datetime,
) -> Select[datetime]:
    reference = select(AssistantTurn.created_at).where(
        AssistantTurn.user_id == user_id,
        AssistantTurn.answer.is_not(None),
        AssistantTurn.created_at > now - settings.assistant_history_retention,
    )
    if conversation_id is not None:
        reference = reference.where(AssistantTurn.conversation_id == conversation_id)
    return reference


def retained_photos(
    user_id: UUID,
    settings: Settings,
    conversation_id: UUID | None,
) -> Select[File]:
    """Ready photos referenced by a completed retained turn, once per file."""
    from campus.modules.files import File  # noqa: PLC0415

    now = clock.now()
    reference = (
        _retained_photo_turns(user_id, settings, conversation_id, now)
        .where(AssistantTurn.photo_ids.contains(array([File.id])))
        .correlate(File)
    )
    return owned_photos(user_id).where(
        File.status == "ready",
        File.expires_at > now,
        reference.exists(),
    )


async def retained_photo_cutoff(
    session: AsyncSession,
    settings: Settings,
    user_id: UUID,
    conversation_id: UUID,
    file_id: UUID,
) -> datetime | None:
    """Find the signing horizon of the last completed claim in this dialogue."""
    latest = await session.scalar(
        _retained_photo_turns(user_id, settings, conversation_id, clock.now())
        .where(AssistantTurn.photo_ids.contains([file_id]))
        .order_by(AssistantTurn.created_at.desc())
        .limit(1)
    )
    return latest + settings.assistant_history_retention if latest is not None else None


async def validate_reused_photos(
    session: AsyncSession,
    settings: Settings,
    user_id: UUID,
    conversation_id: UUID,
    file_ids: Sequence[UUID],
) -> None:
    """Verify retained same-thread originals under the owner and file locks."""
    if not file_ids:
        return
    from campus.modules.files import File  # noqa: PLC0415

    ids = await session.scalars(
        retained_photos(user_id, settings, conversation_id)
        .with_only_columns(File.id)
        .where(File.id.in_(file_ids))
    )
    if len(ids.all()) != len(file_ids):
        raise ProblemError(NOT_FOUND)


async def _check_upload_budget(
    session: AsyncSession, settings: Settings, user_id: UUID, now: datetime
) -> None:
    # The caller holds the per-user assistant transaction lock from signing
    # through commit; parallel requests cannot overbook staging permits.
    from campus.modules.files import File  # noqa: PLC0415

    retained = (
        select(AssistantTurn.id)
        .where(
            AssistantTurn.user_id == user_id,
            AssistantTurn.created_at > now - settings.assistant_history_retention,
            AssistantTurn.answer.is_not(None),
            AssistantTurn.photo_ids.contains(array([File.id])),
        )
        .correlate(File)
        .exists()
    )
    occupied = await session.scalars(
        owned_photos(user_id)
        .with_only_columns(File.id)
        .where(
            File.expires_at > now,
            or_(
                File.upload_expires_at > now,
                and_(File.status != "rejected", ~retained),
            ),
        )
        .limit(settings.assistant_photo_staged_limit)
    )
    if len(occupied.all()) >= settings.assistant_photo_staged_limit:
        raise ProblemError(RATE_LIMITED)


async def ready_photos(
    session: AsyncSession, user_id: UUID, file_ids: Sequence[UUID]
) -> Sequence[File]:
    if not file_ids:
        return ()
    from campus.modules.files import File  # noqa: PLC0415

    files = (
        await session.scalars(
            owned_photos(user_id)
            .where(
                File.id.in_(file_ids),
                File.status == "ready",
                File.expires_at > clock.now(),
            )
            .order_by(File.id)
            .with_for_update()
        )
    ).all()
    if len(files) != len(file_ids):
        raise ProblemError(NOT_FOUND)
    return files


async def retain_photos(
    session: AsyncSession, files: Sequence[File], until: datetime
) -> None:
    from campus.modules.files import expire_later  # noqa: PLC0415

    for file in files:
        if until > file.expires_at:
            file.expires_at = until
            await expire_later(session, file)


async def forget_unreferenced_photos(
    session: AsyncSession,
    user_id: UUID,
    file_ids: set[UUID],
    settings: Settings,
) -> None:
    """Revoke photos removed from one conversation, not another surviving turn."""
    if not file_ids:
        return
    from campus.modules.files import File, expire_later  # noqa: PLC0415

    now = clock.now()
    still_claimed = (
        select(AssistantTurn.id)
        .where(
            AssistantTurn.user_id == user_id,
            AssistantTurn.created_at > now - settings.assistant_history_retention,
            AssistantTurn.photo_ids.contains(array([File.id])),
        )
        .correlate(File)
        .exists()
    )
    # The caller holds the same owner lock as uploads and new message claims.
    # Include pending turns: finishing one can still attach its photos.
    files = await session.scalars(
        owned_photos(user_id)
        .where(File.id.in_(file_ids), ~still_claimed)
        .order_by(File.id)
        .with_for_update()
    )
    for file in files:
        file.status = "rejected"
        file.expires_at = max(now, file.upload_expires_at)
        await expire_later(session, file)


async def forget_photos(
    session: AsyncSession, user_id: UUID, *, settings: Settings | None = None
) -> None:
    from campus.modules.files import (  # noqa: PLC0415
        File,
        delete_photo_variants,
        expire_later,
    )

    files = (
        await session.scalars(owned_photos(user_id).order_by(File.id).with_for_update())
    ).all()
    storage = Storage(settings) if files and settings is not None else None
    for file in files:
        if storage is not None:
            await delete_photo_variants(storage, file, include_source=True)
        file.status = "rejected"
        file.expires_at = max(clock.now(), file.upload_expires_at)
        await expire_later(session, file)
