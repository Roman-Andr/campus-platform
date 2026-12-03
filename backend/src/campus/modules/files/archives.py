"""Server-generated JSON archives in the private file store."""

from datetime import datetime
from uuid import UUID, uuid4

from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Settings
from campus.core.storage import Storage, storage_io
from campus.modules.files.models import File

DATA_EXPORT_PURPOSE = "data_export"


def reserve_data_archive(session: AsyncSession, owner_id: UUID) -> File:
    now = clock.now()
    file = File(
        owner_id=owner_id,
        purpose=DATA_EXPORT_PURPOSE,
        key=f"data-exports/{uuid4()}/campus-data.json",
        upload_expires_at=now,
        expires_at=now,
    )
    session.add(file)
    return file


async def store_data_archive(file: File, data: bytes, settings: Settings) -> datetime:
    await storage_io(Storage(settings).write_json_archive, file.key, data)
    file.size = len(data)
    file.status = "ready"
    file.expires_at = clock.now() + settings.data_export_ttl
    return file.expires_at


async def sign_data_archive(file: File, settings: Settings) -> str | None:
    seconds = int((file.expires_at - clock.now()).total_seconds())
    if file.status != "ready" or seconds < 1:
        return None
    return await storage_io(Storage(settings).presigned_get, file.key, seconds)


async def delete_data_archive(
    session: AsyncSession, file: File, settings: Settings
) -> None:
    await storage_io(Storage(settings).delete, file.key)
    await session.delete(file)
