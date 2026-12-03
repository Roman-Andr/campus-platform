"""Build and refresh listing vectors through the AI gateway."""

from collections.abc import Sequence
from math import hypot, isfinite
from typing import Annotated
from uuid import UUID

import structlog
from sqlalchemy import Select, delete, func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession
from taskiq import AsyncBroker, Context, TaskiqDepends

from campus.core import clock
from campus.core.config import Settings, get_settings
from campus.core.jobs import JobInfo
from campus.core.outbox import add_message, outbox_handlers
from campus.core.tasks import WorkerResources, task
from campus.core.web import ProblemError
from campus.modules.ai import AiGateway
from campus.modules.identity import ai_provider_granted
from campus.modules.listings.embedding_models import (
    INDEX_DIMENSIONS,
    ListingEmbedding,
    ListingEmbeddingState,
    listing_text_hash,
    open_listing,
)
from campus.modules.listings.models import Listing, ListingStatus

logger = structlog.get_logger(__name__)

INDEX_TOPIC = "listing.index_embedding"
REINDEX_TASK = "campus.listings.refresh_embeddings"


def embedding_model(settings: Settings) -> str:
    return settings.ai_embedding_model.strip() if settings.ai_model.strip() else ""


def index_vector(vector: Sequence[float]) -> list[float] | None:
    if not 0 < len(vector) <= INDEX_DIMENSIONS:
        return None
    norm = hypot(*vector)
    if not isfinite(norm) or norm == 0:
        return None
    return [value / norm for value in vector] + [0.0] * (INDEX_DIMENSIONS - len(vector))


def queue_embedding(session: AsyncSession, listing: Listing, action: str) -> None:
    if (
        action in {"published", "edited"}
        and listing.status in {ListingStatus.ACTIVE, ListingStatus.BUSY}
        and embedding_model(get_settings())
    ):
        add_message(session, INDEX_TOPIC, {"listing_id": str(listing.id)})


@outbox_handlers.register(INDEX_TOPIC)
async def _deliver_index_request(_session: AsyncSession, job: JobInfo) -> None:
    listing_id = UUID(job.payload["listing_id"])
    # Taskiq injects Context on the receiving side, after deserialization.
    await index_listing_task.kiq(listing_id)  # type: ignore[call-overload]


def _pending(model: str) -> Select[UUID]:
    return select(Listing.id).where(
        open_listing(clock.now()),
        ai_provider_granted(Listing.author_id),
        ~select(ListingEmbedding.listing_id)
        .where(
            ListingEmbedding.listing_id == Listing.id,
            ListingEmbedding.model == model,
            ListingEmbedding.text_hash == listing_text_hash(),
        )
        .exists(),
    )


async def _index_one(resources: WorkerResources, listing_id: UUID, model: str) -> None:
    async with resources.sessions() as session:
        source = (
            await session.execute(
                select(
                    Listing.author_id,
                    Listing.title,
                    Listing.description,
                    listing_text_hash().label("text_hash"),
                ).where(Listing.id == listing_id, Listing.id.in_(_pending(model)))
            )
        ).one_or_none()
    if source is None:
        return

    gateway = AiGateway(resources.sessions, resources.settings)
    try:
        embedding = await gateway.embed(
            source.author_id,
            f"{source.title}\n\n{source.description}",
            input_type="document",
            provider_timeout=resources.settings.listing_embedding_timeout,
        )
    except ProblemError as error:
        logger.debug("listing_embedding_deferred", reason=error.problem_type.code)
        return
    vector = index_vector(embedding.vector)
    if vector is None:
        logger.warning("invalid_listing_embedding", model=model)
        return

    async with resources.sessions.begin() as session:
        # Serialize the final write with listing edits and purges. Slow provider
        # calls hold no listing lock. Pending detection will pick up any edit.
        current = await session.scalar(
            select(Listing.id)
            .where(
                Listing.id == listing_id,
                open_listing(clock.now()),
                listing_text_hash() == source.text_hash,
            )
            .with_for_update(of=Listing)
        )
        if current is None:
            return
        statement = insert(ListingEmbedding).values(
            listing_id=listing_id,
            model=model,
            dimensions=len(embedding.vector),
            embedding=vector,
            text_hash=source.text_hash,
            indexed_at=clock.now(),
        )
        await session.execute(
            statement.on_conflict_do_update(
                index_elements=[ListingEmbedding.listing_id, ListingEmbedding.model],
                set_={
                    name: statement.excluded[name]
                    for name in ("dimensions", "embedding", "text_hash", "indexed_at")
                },
            )
        )


async def _claim_indexing(session: AsyncSession) -> bool:
    # Keep concurrent deliveries from spending quota twice. Also bound the
    # number of document calls competing with interactive queries for the pool.
    return bool(
        await session.scalar(
            select(
                func.pg_try_advisory_xact_lock(func.hashtextextended(INDEX_TOPIC, 0))
            )
        )
    )


async def _state(session: AsyncSession, model: str) -> ListingEmbeddingState:
    state = await session.get(ListingEmbeddingState, 1)
    if state is None:
        state = ListingEmbeddingState(id=1, active_model=model, scan_after=None)
        session.add(state)
    return state


@task(task_name=INDEX_TOPIC)
async def index_listing_task(
    listing_id: UUID, context: Annotated[Context, TaskiqDepends()]
) -> None:
    resources: WorkerResources = context.state.resources
    if model := embedding_model(resources.settings):
        async with resources.sessions.begin() as session:
            if await _claim_indexing(session):
                await _state(session, model)
                await _index_one(resources, listing_id, model)


async def refresh_embeddings(resources: WorkerResources) -> None:
    """Backfill pending vectors and switch models once all eligible rows are ready."""
    if not (model := embedding_model(resources.settings)):
        return
    async with resources.sessions.begin() as session:
        if not await _claim_indexing(session):
            return
        state = await _state(session, model)
        pending = _pending(model)
        scan = pending
        if state.scan_after is not None:
            scan = scan.where(Listing.id > state.scan_after)
        batch_size = resources.settings.listing_embedding_batch_size
        batch = list(await session.scalars(scan.order_by(Listing.id).limit(batch_size)))
        for listing_id in batch:
            await _index_one(resources, listing_id, model)
        state.scan_after = batch[-1] if len(batch) == batch_size else None
        if state.active_model != model and not await session.scalar(
            select(pending.exists())
        ):
            state.active_model = model
            await session.execute(
                delete(ListingEmbedding).where(ListingEmbedding.model != model)
            )


async def _refresh_task(context: Annotated[Context, TaskiqDepends()]) -> None:
    await refresh_embeddings(context.state.resources)


def register_listing_index_schedule(broker: AsyncBroker, settings: Settings) -> None:
    broker.register_task(
        _refresh_task,
        REINDEX_TASK,
        schedule=[
            {"cron": settings.listing_embedding_cron, "schedule_id": REINDEX_TASK}
        ],
    )


async def delete_embeddings(session: AsyncSession, listing_id: UUID) -> None:
    await session.execute(
        delete(ListingEmbedding).where(ListingEmbedding.listing_id == listing_id)
    )
