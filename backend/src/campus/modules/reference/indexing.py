"""Reconcile forum fragments, expire temporary objects, and build vectors."""

from typing import Annotated
from uuid import UUID

import structlog
from botocore.exceptions import BotoCoreError, ClientError
from sqlalchemy import and_, delete, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from taskiq import AsyncBroker, Context, TaskiqDepends

from campus.core import clock
from campus.core.config import Settings
from campus.core.storage import Storage, storage_io
from campus.core.tasks import WorkerResources
from campus.core.web import ProblemError
from campus.modules.ai import AiGateway
from campus.modules.identity import ai_provider_granted
from campus.modules.reference.extraction import fragments
from campus.modules.reference.models import (
    ReferenceDocument,
    ReferenceFragment,
    ReferenceUpload,
)
from campus.modules.reference.retrieval import index_vector
from campus.modules.reference.sources import current_upload, solved_topics

logger = structlog.get_logger(__name__)
INDEX_TASK = "campus.reference.refresh_index"


async def reconcile_topics(session: AsyncSession, settings: Settings) -> None:
    topics = solved_topics()
    await session.execute(
        delete(ReferenceFragment).where(
            ReferenceFragment.topic_id.is_not(None),
            ~select(topics.c.id)
            .where(
                topics.c.id == ReferenceFragment.topic_id,
                topics.c.digest == ReferenceFragment.topic_digest,
            )
            .exists(),
        )
    )
    pending = await session.execute(
        select(topics)
        .where(
            ~select(ReferenceFragment.id)
            .where(ReferenceFragment.topic_id == topics.c.id)
            .exists()
        )
        .order_by(topics.c.id)
        .limit(settings.reference_index_batch_size)
    )
    for topic in pending:
        context = f"{topic.title}\n\n{topic.body}"
        session.add_all(
            ReferenceFragment(
                topic_id=topic.id,
                topic_digest=topic.digest,
                position=position,
                text=text,
                context=context,
            )
            for position, text in enumerate(
                fragments(
                    topic.answer,
                    settings.reference_chunk_chars,
                    settings.reference_chunk_overlap,
                )
            )
        )


async def _clean_uploads(session: AsyncSession, settings: Settings) -> None:
    if not settings.s3_endpoint_url:
        return
    try:
        storage = Storage(settings)
    except RuntimeError:
        logger.warning("reference_upload_storage_unconfigured")
        return
    due = await session.execute(
        select(ReferenceDocument, ReferenceUpload)
        .join(ReferenceUpload, ReferenceUpload.document_id == ReferenceDocument.id)
        .where(
            ReferenceUpload.expires_at <= clock.now(),
            or_(
                ~ReferenceUpload.staging_cleaned,
                ReferenceUpload.version.is_distinct_from(
                    ReferenceDocument.current_version
                ),
                ReferenceDocument.deleted,
            ),
        )
        .order_by(ReferenceUpload.expires_at)
        .limit(settings.reference_index_batch_size)
        .with_for_update(of=ReferenceDocument, skip_locked=True)
    )
    for document, upload in due:
        try:
            if not upload.staging_cleaned:
                await storage_io(storage.delete, upload.staging_key)
                upload.staging_cleaned = True
            if document.deleted or upload.version != document.current_version:
                await storage_io(storage.delete, upload.source_key)
                await session.delete(upload)
        except BotoCoreError, ClientError:
            logger.warning(
                "reference_upload_cleanup_deferred", upload_id=str(upload.id)
            )
    await session.flush()
    await session.execute(
        delete(ReferenceDocument).where(
            or_(ReferenceDocument.current_version == 0, ReferenceDocument.deleted),
            ~select(ReferenceUpload.id)
            .where(ReferenceUpload.document_id == ReferenceDocument.id)
            .exists(),
        )
    )


async def _write_vector(
    resources: WorkerResources, fragment_ids: list[UUID], model: str
) -> None:
    uploads = current_upload()
    topics = solved_topics()
    async with resources.sessions() as session:
        rows = (
            await session.execute(
                select(
                    ReferenceFragment.id,
                    ReferenceFragment.context,
                    ReferenceFragment.text,
                    uploads.c.uploader_id,
                    topics.c.question_author,
                    topics.c.answer_author,
                )
                .outerjoin(uploads, uploads.c.id == ReferenceFragment.upload_id)
                .outerjoin(
                    topics,
                    and_(
                        topics.c.id == ReferenceFragment.topic_id,
                        topics.c.digest == ReferenceFragment.topic_digest,
                    ),
                )
                .where(
                    ReferenceFragment.id.in_(fragment_ids),
                    or_(
                        and_(
                            uploads.c.uploader_id.is_not(None),
                            ai_provider_granted(uploads.c.uploader_id),
                        ),
                        and_(
                            topics.c.question_author.is_not(None),
                            topics.c.answer_author.is_not(None),
                            ai_provider_granted(topics.c.question_author),
                            ai_provider_granted(topics.c.answer_author),
                        ),
                    ),
                )
            )
        ).all()
    gateway = AiGateway(resources.sessions, resources.settings)
    for row in rows:
        author = row.uploader_id or row.question_author
        source_users = (
            frozenset({row.answer_author}) if row.answer_author else frozenset()
        )
        try:
            embedding = await gateway.embed(
                author,
                "\n\n".join(filter(None, (row.context, row.text))),
                input_type="document",
                model=model,
                provider_timeout=resources.settings.listing_embedding_timeout,
                source_users=source_users,
            )
            vector = index_vector(embedding.vector)
        except ProblemError as error:
            logger.debug("reference_embedding_deferred", reason=error.problem_type.code)
            vector = None
        async with resources.sessions.begin() as session:
            fragment = await session.get(
                ReferenceFragment, row.id, with_for_update=True
            )
            if fragment is not None:
                fragment.embedding_attempt_at = clock.now()
                if vector is not None:
                    fragment.embedding = vector
                    fragment.embedding_model = model


async def refresh_reference(resources: WorkerResources) -> None:
    settings = resources.settings
    async with resources.sessions.begin() as lock:
        if not await lock.scalar(
            select(func.pg_try_advisory_xact_lock(func.hashtextextended(INDEX_TASK, 0)))
        ):
            return
        async with resources.sessions.begin() as session:
            await reconcile_topics(session, settings)
        async with resources.sessions.begin() as session:
            await _clean_uploads(session, settings)
        model = settings.ai_embedding_model.strip()
        if not settings.ai_model.strip() or not model:
            return
        async with resources.sessions.begin() as session:
            uploads = current_upload()
            topics = solved_topics()
            pending = select(ReferenceFragment.id).where(
                ReferenceFragment.embedding_model.is_distinct_from(model),
                or_(
                    select(uploads.c.id)
                    .where(
                        uploads.c.id == ReferenceFragment.upload_id,
                        ai_provider_granted(uploads.c.uploader_id),
                    )
                    .exists(),
                    select(topics.c.id)
                    .where(
                        topics.c.id == ReferenceFragment.topic_id,
                        topics.c.digest == ReferenceFragment.topic_digest,
                        ai_provider_granted(topics.c.question_author),
                        ai_provider_granted(topics.c.answer_author),
                    )
                    .exists(),
                ),
            )
            batch = list(
                await session.scalars(
                    pending.order_by(
                        ReferenceFragment.embedding_attempt_at.asc().nulls_first(),
                        ReferenceFragment.id,
                    ).limit(settings.reference_index_batch_size)
                )
            )
        if batch:
            await _write_vector(resources, batch, model)


async def _refresh_task(context: Annotated[Context, TaskiqDepends()]) -> None:
    await refresh_reference(context.state.resources)


def register_reference_index(broker: AsyncBroker, settings: Settings) -> None:
    broker.register_task(
        _refresh_task,
        INDEX_TASK,
        schedule=[{"cron": settings.reference_index_cron, "schedule_id": INDEX_TASK}],
    )
