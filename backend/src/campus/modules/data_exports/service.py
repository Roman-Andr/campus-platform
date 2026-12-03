"""Queue export work in PostgreSQL and process it in a scheduled Taskiq task."""

from functools import partial
from typing import Annotated
from uuid import UUID

from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker
from taskiq import AsyncBroker, Context, TaskiqDepends

from campus.core import clock
from campus.core.anonymization import AccountAnonymized, on_account_anonymized
from campus.core.config import Locale, Settings
from campus.core.data_export import build_archive
from campus.core.i18n import N_, translate
from campus.core.jobs import Handlers, JobInfo, RetryPolicy, run_due_jobs
from campus.core.mail import queue_email
from campus.core.tasks import WorkerResources
from campus.modules.data_exports.models import DataExport
from campus.modules.files import (
    File,
    delete_data_archive,
    reserve_data_archive,
    store_data_archive,
)
from campus.modules.identity import User, export_addresses

EXPORT_TASK = "campus.data_exports.process_due"
GENERATE = "data_exports.generate"


async def request_export(
    session: AsyncSession, owner_id: UUID, locale: Locale
) -> DataExport:
    # Only POST requests need this lock. The worker locks the job row instead,
    # so a duplicate POST can return a pending export during a slow upload.
    await session.execute(
        select(
            func.pg_advisory_xact_lock(
                func.hashtextextended(f"data-export:{owner_id}", 0)
            )
        )
    )
    pending = await session.scalar(
        select(DataExport).where(
            DataExport.owner_id == owner_id, DataExport.is_pending()
        )
    )
    if pending is not None:
        return pending

    file = reserve_data_archive(session, owner_id)
    await session.flush()
    export = DataExport(
        owner_id=owner_id,
        file_id=file.id,
        locale=locale,
        topic=GENERATE,
        payload={},
        available_at=clock.now(),
    )
    session.add(export)
    await session.flush()
    return export


async def _generate(session: AsyncSession, job: JobInfo, *, settings: Settings) -> None:
    export = (
        await session.scalars(select(DataExport).where(DataExport.id == job.id))
    ).one()
    user = (await session.scalars(select(User).where(User.id == export.owner_id))).one()
    file = (await session.scalars(select(File).where(File.id == export.file_id))).one()
    addresses = {row.email.casefold() for row in await export_addresses(session, user)}
    archive = await build_archive(session, user.id, addresses)
    export.expires_at = await store_data_archive(file, archive, settings)
    queue_email(
        session,
        to=user.email,
        subject=translate(N_("Your Campus data export is ready"), export.locale),
        text=translate(
            N_("Open Campus to download your data before the export expires."),
            export.locale,
        ),
    )


async def _remove_archive(
    session: AsyncSession, export: DataExport, settings: Settings
) -> None:
    file = (await session.scalars(select(File).where(File.id == export.file_id))).one()
    export.file_id = None
    await session.flush()
    await delete_data_archive(session, file, settings)


@on_account_anonymized
async def erase_account_exports(
    session: AsyncSession, event: AccountAnonymized
) -> None:
    exports = await session.scalars(
        select(DataExport)
        .where(DataExport.owner_id == event.user_id)
        .order_by(DataExport.id)
        .with_for_update()
    )
    for export in exports:
        if export.file_id is not None:
            await _remove_archive(session, export, event.settings)
        await session.delete(export)


async def _delete_due(
    sessions: async_sessionmaker[AsyncSession], settings: Settings
) -> None:
    for _ in range(settings.job_batch_size):
        async with sessions() as session, session.begin():
            export = await session.scalar(
                select(DataExport)
                .where(
                    DataExport.file_id.is_not(None),
                    or_(
                        DataExport.failed_at.is_not(None),
                        DataExport.expires_at <= clock.now(),
                    ),
                )
                .order_by(DataExport.expires_at, DataExport.id)
                .limit(1)
                .with_for_update(skip_locked=True)
            )
            if export is None:
                return
            await _remove_archive(session, export, settings)


async def process_data_exports(
    sessions: async_sessionmaker[AsyncSession], settings: Settings
) -> None:
    handlers = Handlers()
    handlers.register(GENERATE)(partial(_generate, settings=settings))
    await run_due_jobs(
        sessions,
        DataExport,
        handlers,
        RetryPolicy.from_settings(settings),
        limit=settings.job_batch_size,
    )
    await _delete_due(sessions, settings)


async def _run_data_exports(context: Annotated[Context, TaskiqDepends()]) -> None:
    resources: WorkerResources = context.state.resources
    await process_data_exports(resources.sessions, resources.settings)


def register_data_export_task(broker: AsyncBroker, settings: Settings) -> None:
    broker.register_task(
        _run_data_exports,
        EXPORT_TASK,
        schedule=[{"cron": settings.data_export_cron, "schedule_id": "data-exports"}],
    )
