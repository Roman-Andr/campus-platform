"""Retryable image processing and expiry, serialized with attachment changes."""

from collections.abc import Sequence
from io import BytesIO
from uuid import UUID

from PIL import Image, ImageOps, UnidentifiedImageError
from pillow_heif import register_heif_opener
from sqlalchemy import and_, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.anonymization import AccountAnonymized, on_account_anonymized
from campus.core.config import Settings, get_settings
from campus.core.deadlines import deadline_handlers, schedule_deadline
from campus.core.i18n import N_
from campus.core.jobs import JobInfo
from campus.core.outbox import outbox_handlers
from campus.core.storage import Storage, storage_io
from campus.core.web import ProblemError, ProblemType
from campus.modules.files.archives import DATA_EXPORT_PURPOSE
from campus.modules.files.models import ASSISTANT_PHOTO, CHAT_DOCUMENT, CHAT_VOICE, File
from campus.modules.listings import CONFLICT, Listing, register_archive_purger

register_heif_opener()

DOCUMENT_PHOTOS_FORBIDDEN = ProblemType(
    "lost_and_found_document_photos_forbidden",
    422,
    N_("Document photos are forbidden"),
    N_("A document notice can only publish the document type and place."),
)


class InvalidPhotoError(ValueError):
    """Permanent content failure; storage failures must propagate for retry."""


def transcode(data: bytes, settings: Settings) -> tuple[bytes, bytes]:
    if not data or len(data) > settings.photo_max_bytes:
        raise InvalidPhotoError("invalid_size")
    try:
        with Image.open(BytesIO(data)) as source:
            if source.format not in {"JPEG", "PNG", "WEBP", "HEIF"}:
                raise InvalidPhotoError("unsupported_image")
            if source.width * source.height > settings.photo_max_pixels:
                raise InvalidPhotoError("too_many_pixels")
            source.load()
            oriented = ImageOps.exif_transpose(source).convert("RGB")
            # A fresh pixel-only image carries neither EXIF nor ICC/XMP/comments.
            clean = Image.new("RGB", oriented.size)
            clean.paste(oriented)
            full = BytesIO()
            clean.save(full, "JPEG", quality=settings.photo_jpeg_quality)
            clean.thumbnail((settings.photo_preview_size, settings.photo_preview_size))
            preview = BytesIO()
            clean.save(preview, "JPEG", quality=settings.photo_jpeg_quality)
            return full.getvalue(), preview.getvalue()
    except (
        UnidentifiedImageError,
        OSError,
        SyntaxError,
        Image.DecompressionBombError,
        Image.DecompressionBombWarning,
    ) as error:
        raise InvalidPhotoError("invalid_image") from error


async def locked_file(session: AsyncSession, file_id: UUID) -> File | None:
    return await session.scalar(
        select(File).where(File.id == file_id).with_for_update()
    )


async def expire_later(session: AsyncSession, file: File) -> None:
    # Append instead of upserting: a runner locks its deadline before the
    # file, while attachment locks the file first. Avoid a lock inversion.
    # Old deadlines simply observe the current expires_at and do nothing.
    await schedule_deadline(
        session,
        "files.expire",
        file.expires_at,
        {"file_id": str(file.id)},
    )


@outbox_handlers.register("files.process")
async def process_photo(session: AsyncSession, job: JobInfo) -> None:
    file = await locked_file(session, UUID(job.payload["file_id"]))
    if file is None or file.status != "processing" or file.purpose == CHAT_VOICE:
        return
    settings = get_settings()
    storage = Storage(settings)
    data = await storage_io(storage.read, file.key + "/source")
    file.size = len(data)
    try:
        full, preview = await storage_io(transcode, data, settings)
    except InvalidPhotoError as error:
        file.status, file.rejection_reason = "rejected", str(error)
        return
    # Deterministic keys make partial writes and transaction retries harmless.
    # Keep the source until expiry: a failed DB commit must remain retryable.
    await storage_io(storage.write, file.key + "/photo", full)
    await storage_io(storage.write, file.key + "/preview", preview)
    file.size, file.status = len(data), "ready"


async def delete_photo_variants(
    storage: Storage, file: File, *, include_source: bool = False
) -> None:
    for suffix in ("/photo", "/preview"):
        await storage_io(storage.delete, file.key + suffix)
    if include_source:
        await storage_io(storage.delete, file.key + "/source")


def _retains_photo_variants(file: File) -> bool:
    if file.chat_id is not None:
        # Attached chat photos belong to the chat's deleted-message cleanup.
        return file.message_id is not None
    return any(
        attachment is not None
        for attachment in (
            file.listing_id,
            file.profile_user_id,
            file.dispute_id,
            file.page_id,
            file.publication_id,
        )
    )


@outbox_handlers.register("files.cancel_chat_document")
async def cancel_chat_document_object(session: AsyncSession, job: JobInfo) -> None:
    file = await locked_file(session, UUID(job.payload["file_id"]))
    if file is not None and file.purpose == CHAT_DOCUMENT and file.status == "rejected":
        await storage_io(Storage(get_settings()).delete, file.key)
        if file.message_id is not None:
            await session.delete(file)


@outbox_handlers.register("files.cancel_chat_voice")
async def cancel_chat_voice_object(session: AsyncSession, job: JobInfo) -> None:
    file = await locked_file(session, UUID(job.payload["file_id"]))
    if file is None or file.purpose != CHAT_VOICE or file.status != "rejected":
        return
    await storage_io(Storage(get_settings()).delete, file.key)
    # Unlinked cancellations retain their request-key tombstone until expiry.
    if file.message_id is not None:
        await session.delete(file)


@deadline_handlers.register("files.expire")
async def expire_photo(session: AsyncSession, job: JobInfo) -> None:
    file = await locked_file(session, UUID(job.payload["file_id"]))
    if file is None or file.expires_at > clock.now():
        return
    storage = Storage(get_settings())
    if file.purpose in (CHAT_DOCUMENT, CHAT_VOICE):
        if file.message_id is None:
            await storage_io(storage.delete, file.key)
            await session.delete(file)
        return
    # Expiry is never earlier than the upload credential expiration. Otherwise
    # a still-valid POST could recreate a source after cleanup removed its row.
    await storage_io(storage.delete, file.key + "/source")
    if not _retains_photo_variants(file):
        await delete_photo_variants(storage, file)
        await session.delete(file)


@register_archive_purger("photos")
async def purge_listing_photos(
    session: AsyncSession, listing: Listing, settings: Settings
) -> int:
    """Delete photos still attached to a purged listing, objects first.

    The caller holds the listing lock, which attachment changes take before
    file locks: a file moved to another listing or detached earlier is no
    longer selected here. S3 deletion of a missing object succeeds, so a
    rolled-back purge is simply repeated.
    """
    files = list(
        await session.scalars(
            select(File)
            .where(File.listing_id == listing.id)
            .order_by(File.id)
            .with_for_update()
        )
    )
    if not files:
        return 0
    storage = Storage(settings)
    for file in files:
        await delete_photo_variants(storage, file, include_source=True)
        await session.delete(file)
    return len(files)


@on_account_anonymized
async def erase_account_photos(session: AsyncSession, event: AccountAnonymized) -> None:
    # Attached chat photos and evidence follow their conversation or case.
    # The assistant handler erases its own photos after locking the dialogue.
    files = list(
        await session.scalars(
            select(File)
            .where(
                File.purpose.notin_((DATA_EXPORT_PURPOSE, ASSISTANT_PHOTO)),
                or_(
                    File.profile_user_id == event.user_id,
                    (File.owner_id == event.user_id)
                    & File.purpose.in_((CHAT_DOCUMENT, CHAT_VOICE)),
                    File.listing_id.in_(
                        select(Listing.id).where(Listing.author_id == event.user_id)
                    ),
                    and_(
                        File.owner_id == event.user_id,
                        File.listing_id.is_(None),
                        File.message_id.is_(None),
                        File.dispute_id.is_(None),
                        File.page_id.is_(None),
                        File.publication_id.is_(None),
                    ),
                ),
            )
            .order_by(File.id)
            .with_for_update()
        )
    )
    if not files:
        return
    storage = Storage(event.settings)
    for file in files:
        if file.purpose in (CHAT_DOCUMENT, CHAT_VOICE):
            await storage_io(storage.delete, file.key)
            await session.delete(file)
            continue
        await delete_photo_variants(storage, file, include_source=True)
        if file.upload_expires_at > clock.now():
            # An already issued upload credential can still write the source.
            # Leave the expiry job a tombstone so it can remove it again.
            file.profile_user_id = None
            file.listing_id = None
            file.position = None
            file.status = "rejected"
            file.expires_at = file.upload_expires_at
            await expire_later(session, file)
        else:
            await session.delete(file)


async def ordered_listing_photos(
    session: AsyncSession, listing_id: UUID
) -> Sequence[File]:
    return (
        await session.scalars(
            select(File)
            .where(File.listing_id == listing_id, File.status == "ready")
            .order_by(File.position, File.id)
        )
    ).all()


async def replace_listing_photos(
    session: AsyncSession,
    listing: Listing,
    owner_id: UUID,
    file_ids: Sequence[UUID],
    settings: Settings,
) -> None:
    """Attach ready uploads to a new or locked listing in the caller transaction."""
    if file_ids and listing.is_document_notice:
        raise ProblemError(DOCUMENT_PHOTOS_FORBIDDEN)
    if len(file_ids) > settings.photo_listing_limit or len(set(file_ids)) != len(
        file_ids
    ):
        raise ProblemError(CONFLICT)
    files = list(
        await session.scalars(
            select(File)
            .where((File.listing_id == listing.id) | File.id.in_(file_ids))
            .order_by(File.id)
            .with_for_update()
        )
    )
    by_id = {file.id: file for file in files}
    for file_id in file_ids:
        file = by_id.get(file_id)
        if (
            file is None
            or file.owner_id != owner_id
            or file.status != "ready"
            or file.purpose != "listing_photo"
            or file.listing_id not in (None, listing.id)
            or file.page_id is not None
            or file.publication_id is not None
            or (file.listing_id is None and file.expires_at <= clock.now())
        ):
            raise ProblemError(CONFLICT)
    for file in files:
        if file.id in file_ids:
            file.listing_id, file.position = listing.id, file_ids.index(file.id)
        else:
            file.listing_id, file.position = None, None
            file.expires_at = max(
                file.upload_expires_at, clock.now() + settings.photo_unattached_ttl
            )
            await expire_later(session, file)
