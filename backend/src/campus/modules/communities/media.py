"""Private covers and revision-aware post attachments."""

from uuid import UUID

from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Settings
from campus.core.storage import Storage
from campus.core.web import ProblemError
from campus.modules.files import File, PhotoOutput, expire_later
from campus.modules.publications import CONFLICT, Page, Publication, PublicationVersion


async def photos(
    session: AsyncSession, ids: list[UUID], settings: Settings
) -> list[PhotoOutput]:
    if not ids:
        return []
    files = await session.scalars(
        select(File).where(File.id.in_(ids), File.status == "ready")
    )
    storage = Storage(settings)
    expires_at = clock.now() + settings.photo_read_ttl
    by_id = {
        file.id: PhotoOutput(
            id=file.id,
            url=storage.url(file.key + "/photo"),
            preview_url=storage.url(file.key + "/preview"),
            expires_at=expires_at,
        )
        for file in files
    }
    return [by_id[file_id] for file_id in ids if file_id in by_id]


async def page_covers(
    session: AsyncSession, page_ids: list[UUID], settings: Settings
) -> dict[UUID, PhotoOutput]:
    if not page_ids:
        return {}
    rows = await session.execute(
        select(File.id, File.page_id).where(File.page_id.in_(page_ids))
    )
    page_by_cover = {
        file_id: page_id for file_id, page_id in rows if page_id is not None
    }
    return {
        page_by_cover[photo.id]: photo
        for photo in await photos(session, list(page_by_cover), settings)
    }


def require_upload(file: File | None, owner_id: UUID) -> File:
    if (
        file is None
        or file.owner_id != owner_id
        or file.status != "ready"
        or file.purpose != "listing_photo"
        or file.expires_at <= clock.now()
        or file.listing_id is not None
        or file.profile_user_id is not None
        or file.chat_id is not None
        or file.dispute_id is not None
        or file.page_id is not None
        or file.publication_id is not None
    ):
        raise ProblemError(CONFLICT)
    return file


async def attach_cover(
    session: AsyncSession, page: Page, owner_id: UUID, file_id: UUID
) -> None:
    file = await session.get(File, file_id, with_for_update=True)
    require_upload(file, owner_id).page_id = page.id


async def set_post_photos(
    session: AsyncSession,
    post: Publication,
    actor_id: UUID,
    ids: list[UUID],
    settings: Settings,
) -> None:
    if len(ids) > settings.photo_listing_limit or len(set(ids)) != len(ids):
        raise ProblemError(CONFLICT)
    files = await session.scalars(
        select(File).where(File.id.in_(ids)).order_by(File.id).with_for_update()
    )
    by_id = {file.id: file for file in files}
    for file_id in ids:
        file = by_id.get(file_id)
        if file is not None and file.publication_id == post.id:
            continue
        require_upload(file, actor_id).publication_id = post.id
    post.photo_ids = ids


async def expire_media(session: AsyncSession, file: File) -> None:
    file.page_id = None
    file.publication_id = None
    file.expires_at = max(clock.now(), file.upload_expires_at)
    await expire_later(session, file)


async def purge_publications(session: AsyncSession, settings: Settings) -> int:
    cutoff = clock.now() - settings.publication_retention
    expired_versions = select(PublicationVersion.publication_id).where(
        PublicationVersion.created_at <= cutoff
    )
    posts = await session.scalars(
        select(Publication)
        .where(
            (Publication.deleted_at <= cutoff) | Publication.id.in_(expired_versions)
        )
        .order_by(Publication.id)
        .with_for_update()
    )
    purged = 0
    for post in posts:
        await session.execute(
            delete(PublicationVersion).where(
                PublicationVersion.publication_id == post.id,
                PublicationVersion.created_at <= cutoff,
            )
        )
        remove = post.deleted_at is not None and post.deleted_at <= cutoff
        kept_ids: set[UUID] = set()
        if not remove:
            kept_ids.update(post.photo_ids)
            versions = await session.scalars(
                select(PublicationVersion.photo_ids).where(
                    PublicationVersion.publication_id == post.id
                )
            )
            for ids in versions:
                kept_ids.update(ids)
        files = await session.scalars(
            select(File)
            .where(File.publication_id == post.id, File.id.not_in(kept_ids))
            .order_by(File.id)
            .with_for_update()
        )
        for file in files:
            await expire_media(session, file)
        if remove:
            await session.delete(post)
            purged += 1
    return purged
