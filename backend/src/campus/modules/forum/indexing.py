"""Index forum text in bounded, consent-aware Taskiq batches."""

from typing import Annotated

import structlog
from sqlalchemy import and_, cast, func, literal, or_, select
from sqlalchemy.dialects.postgresql import insert
from taskiq import AsyncBroker, Context, TaskiqDepends

from campus.core import clock
from campus.core.config import Settings
from campus.core.tasks import WorkerResources
from campus.core.web import ProblemError
from campus.modules.ai import AiGateway, embedding_model, index_vector
from campus.modules.forum.search import ForumEmbedding, document_hash, forum_documents
from campus.modules.identity import ai_provider_granted

logger = structlog.get_logger(__name__)
INDEX_TASK = "campus.forum.refresh_embeddings"


async def refresh_forum_embeddings(resources: WorkerResources) -> None:
    settings = resources.settings
    if not (model := embedding_model(settings)):
        return
    gateway = AiGateway(resources.sessions, settings)
    async with resources.sessions.begin() as lock:
        if not await lock.scalar(
            select(func.pg_try_advisory_xact_lock(func.hashtextextended(INDEX_TASK, 0)))
        ):
            return
        sources = forum_documents().subquery()
        digest = document_hash(sources.c.document).label("text_hash")
        batch = (
            await lock.execute(
                select(
                    sources.c.id,
                    sources.c.topic_id,
                    sources.c.comment_id,
                    sources.c.author_id,
                    sources.c.document,
                    digest,
                )
                .outerjoin(ForumEmbedding, ForumEmbedding.id == sources.c.id)
                .where(
                    sources.c.author_id.is_not(None),
                    ai_provider_granted(sources.c.author_id),
                    or_(
                        ForumEmbedding.indexed_at.is_(None),
                        ForumEmbedding.model != model,
                        ForumEmbedding.text_hash != digest,
                    ),
                )
                .order_by(ForumEmbedding.attempted_at.asc().nulls_first(), sources.c.id)
                .limit(settings.forum_embedding_batch_size)
            )
        ).all()
        for row in batch:
            try:
                embedding = await gateway.embed_forum_document(
                    row.author_id, row.document, model
                )
                vector = index_vector(embedding.vector)
                dimensions = len(embedding.vector) if vector is not None else None
            except ProblemError as error:
                logger.debug("forum_embedding_deferred", reason=error.problem_type.code)
                vector = dimensions = None

            # Check the live source in the write statement. Search also checks the
            # hash, so concurrent edits cannot use an earlier version's vector.
            async with resources.sessions.begin() as session:
                now = clock.now()
                values = insert(ForumEmbedding).from_select(
                    [
                        "id",
                        "topic_id",
                        "comment_id",
                        "text_hash",
                        "model",
                        "dimensions",
                        "embedding",
                        "attempted_at",
                        "indexed_at",
                    ],
                    select(
                        sources.c.id,
                        sources.c.topic_id,
                        sources.c.comment_id,
                        digest,
                        literal(model, ForumEmbedding.model.type),
                        literal(dimensions, ForumEmbedding.dimensions.type),
                        cast(
                            literal(vector, ForumEmbedding.embedding.type),
                            ForumEmbedding.embedding.type,
                        ),
                        literal(now, ForumEmbedding.attempted_at.type),
                        literal(
                            now if vector is not None else None,
                            ForumEmbedding.indexed_at.type,
                        ),
                    ).where(
                        and_(
                            sources.c.id == row.id,
                            digest == row.text_hash,
                            ai_provider_granted(sources.c.author_id),
                        )
                    ),
                )
                await session.execute(
                    values.on_conflict_do_update(
                        index_elements=[ForumEmbedding.id],
                        set_={
                            name: values.excluded[name]
                            for name in (
                                "text_hash",
                                "model",
                                "dimensions",
                                "embedding",
                                "attempted_at",
                                "indexed_at",
                            )
                        },
                    )
                )


async def _refresh_task(context: Annotated[Context, TaskiqDepends()]) -> None:
    await refresh_forum_embeddings(context.state.resources)


def register_forum_embedding_schedule(broker: AsyncBroker, settings: Settings) -> None:
    broker.register_task(
        _refresh_task,
        INDEX_TASK,
        schedule=[{"cron": settings.forum_embedding_cron, "schedule_id": INDEX_TASK}],
    )
