"""Private, processed photos attached when opening a dispute."""

from collections.abc import Sequence
from http import HTTPStatus
from uuid import UUID

from botocore.exceptions import BotoCoreError, ClientError
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.storage import Storage, storage_io
from campus.core.web import ProblemError, ProblemType
from campus.core.web.problems import NOT_FOUND
from campus.modules.files import File, PhotoOutput

ATTACHMENTS_INVALID = ProblemType(
    "dispute_attachments_invalid",
    422,
    N_("Invalid dispute attachments"),
    N_("Choose up to {max} distinct, ready and unattached photos you uploaded."),
)
ATTACHMENTS_UNAVAILABLE = ProblemType(
    "dispute_attachments_unavailable",
    503,
    N_("Dispute attachments unavailable"),
    N_("Photo storage is temporarily unavailable. Try again later."),
)


class DisputeAttachmentsInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    attachment_file_ids: list[UUID] = Field(
        default_factory=list,
        max_length=10,
        description=(
            "Optional distinct photo IDs from POST /files/photo-uploads."
            " Complete each upload and wait for ready status. Photos must"
            " belong to the caller and be unexpired and unattached."
            " Attachments are saved only when a new case is created."
        ),
    )


class DisputePhotoOut(PhotoOutput):
    """Short-lived bearer links to the processed case photo and its preview."""


async def _photo_exists(storage: Storage, file: File) -> bool:
    try:
        for suffix in ("/photo", "/preview"):
            size, _etag = await storage_io(storage.object_metadata, file.key + suffix)
            if size <= 0:
                return False
    except ClientError as error:
        if error.response["ResponseMetadata"]["HTTPStatusCode"] == HTTPStatus.NOT_FOUND:
            return False
        raise ProblemError(ATTACHMENTS_UNAVAILABLE) from None
    except BotoCoreError:
        raise ProblemError(ATTACHMENTS_UNAVAILABLE) from None
    return True


def _storage(settings: Settings) -> Storage:
    try:
        return Storage(settings)
    except RuntimeError:
        raise ProblemError(ATTACHMENTS_UNAVAILABLE) from None


async def attach_dispute_photos(
    session: AsyncSession,
    dispute_id: UUID,
    owner_id: UUID,
    file_ids: Sequence[UUID],
    settings: Settings,
) -> None:
    if not file_ids:
        return
    limit = settings.dispute_attachment_limit
    if len(file_ids) > limit or len(set(file_ids)) != len(file_ids):
        raise ProblemError(ATTACHMENTS_INVALID, max=limit)
    files = list(
        await session.scalars(
            select(File)
            .where(
                File.id.in_(file_ids),
                File.owner_id == owner_id,
                File.purpose == "listing_photo",
                File.status == "ready",
                File.listing_id.is_(None),
                File.profile_user_id.is_(None),
                File.chat_id.is_(None),
                File.dispute_id.is_(None),
            )
            .order_by(File.id)
            .with_for_update()
        )
    )
    if len(files) != len(file_ids) or any(
        file.expires_at <= clock.now() for file in files
    ):
        raise ProblemError(ATTACHMENTS_INVALID, max=limit)
    storage = _storage(settings)
    for file in files:
        if not await _photo_exists(storage, file):
            raise ProblemError(ATTACHMENTS_INVALID, max=limit)
        file.dispute_id = dispute_id
        file.purpose = "dispute_photo"


async def attachment_file_ids(session: AsyncSession, dispute_id: UUID) -> list[UUID]:
    return list(
        await session.scalars(
            select(File.id).where(File.dispute_id == dispute_id).order_by(File.id)
        )
    )


async def read_dispute_photo(
    session: AsyncSession, dispute_id: UUID, file_id: UUID, settings: Settings
) -> DisputePhotoOut:
    """Issue short-lived URLs after the caller has checked case access."""
    file = await session.scalar(
        select(File).where(
            File.id == file_id, File.dispute_id == dispute_id, File.status == "ready"
        )
    )
    if file is None:
        raise ProblemError(NOT_FOUND)
    storage = _storage(settings)
    if not await _photo_exists(storage, file):
        raise ProblemError(NOT_FOUND)
    return DisputePhotoOut(
        id=file.id,
        url=storage.url(file.key + "/photo"),
        preview_url=storage.url(file.key + "/preview"),
        expires_at=clock.now() + settings.photo_read_ttl,
    )
