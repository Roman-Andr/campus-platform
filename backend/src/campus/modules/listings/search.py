"""Hybrid ranking of candidates from the same catalog scope."""

import asyncio
import base64
from collections import defaultdict
from datetime import datetime
from typing import Any
from uuid import UUID

import structlog
from sqlalchemy import (
    ColumnElement,
    Select,
    and_,
    func,
    literal,
    literal_column,
    or_,
    select,
    text,
)
from sqlalchemy.dialects.postgresql import ARRAY
from sqlalchemy.dialects.postgresql import UUID as PG_UUID
from sqlalchemy.exc import DBAPIError
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker
from sqlalchemy.orm import contains_eager

from campus.core.config import Settings
from campus.core.web import ProblemError
from campus.core.web.pagination import PageParams
from campus.modules.ai import AiGateway, Embedding
from campus.modules.identity import ai_provider_allowed
from campus.modules.listings.embedding_models import (
    ListingEmbedding,
    ListingEmbeddingState,
    listing_text_hash,
)
from campus.modules.listings.indexing import embedding_model, index_vector
from campus.modules.listings.models import Listing, Skill

logger = structlog.get_logger(__name__)
_pending_queries: set[asyncio.Task[Embedding]] = set()


def _finish_query(task: asyncio.Task[Embedding]) -> None:
    _pending_queries.discard(task)
    try:
        task.result()
    except asyncio.CancelledError, ProblemError:
        pass
    except Exception:
        logger.exception("listing_query_embedding_failed")


async def _query_embedding(
    sessions: async_sessionmaker[AsyncSession],
    settings: Settings,
    user_id: UUID,
    q: str,
    model: str,
) -> Embedding | None:
    deadline = asyncio.get_running_loop().time() + settings.ai_embedding_timeout
    call = asyncio.create_task(
        AiGateway(sessions, settings).embed(
            user_id, q, input_type="query", model=model, deadline=deadline
        )
    )
    _pending_queries.add(call)
    call.add_done_callback(_finish_query)
    try:
        done, _ = await asyncio.wait({call}, timeout=settings.ai_embedding_timeout)
        if done:
            return call.result()
    except ProblemError:
        pass
    # An expired gateway deadline prevents new provider work. Keep the task
    # alive to settle any reserved quota without delaying full-text fallback.
    return None


async def _semantic_candidates(  # noqa: PLR0913, PLR0917
    session: AsyncSession,
    sessions: async_sessionmaker[AsyncSession],
    scope: Select[tuple[Listing]],
    settings: Settings,
    user_id: UUID,
    q: str,
) -> list[UUID]:
    active = await session.get(ListingEmbeddingState, 1)
    if active is None:
        return []
    embedding = await _query_embedding(
        sessions, settings, user_id, q, active.active_model
    )
    if embedding is None or (vector := index_vector(embedding.vector)) is None:
        return []

    distance = ListingEmbedding.embedding.cosine_distance(vector)
    candidates = (
        scope.with_only_columns(Listing.id, distance.label("distance"))
        .join(ListingEmbedding, ListingEmbedding.listing_id == Listing.id)
        .where(
            ListingEmbedding.model == embedding.model,
            ListingEmbedding.dimensions == len(embedding.vector),
            ListingEmbedding.text_hash == listing_text_hash(),
        )
        .order_by(distance)
        .limit(settings.listing_search_candidates)
        .cte("semantic_candidates")
        .prefix_with("MATERIALIZED")
    )
    savepoint = await session.begin_nested()
    try:
        await session.execute(text("SET LOCAL hnsw.iterative_scan = strict_order"))
        await session.scalar(
            select(
                func.set_config(
                    "statement_timeout",
                    f"{settings.listing_search_vector_sql_timeout_ms}ms",
                    True,
                )
            )
        )
        return list(
            await session.scalars(
                select(candidates.c.id)
                .where(
                    candidates.c.distance <= 1 - settings.listing_search_min_similarity
                )
                .order_by(candidates.c.distance, candidates.c.id.desc())
            )
        )
    except DBAPIError as error:
        if getattr(error.orig, "sqlstate", None) == "57014":
            return []
        raise
    finally:
        # The setting belongs to the vector lookup. Full-text ranking and
        # the rest of the request retain their ordinary database timeouts.
        await savepoint.rollback()


def _fuse(lexical: list[UUID], semantic: list[UUID], k: int) -> list[UUID]:
    scores: dict[UUID, float] = defaultdict(float)
    for candidates in (lexical, semantic):
        for rank, listing_id in enumerate(candidates, start=1):
            scores[listing_id] += 1 / (k + rank)
    return sorted(scores, key=lambda listing_id: (-scores[listing_id], listing_id))


def encode_search_cursor(promoted: list[UUID], cursor: str) -> str:
    if not promoted:
        return cursor
    ids = b"".join(item.bytes for item in promoted)
    packed = base64.urlsafe_b64encode(ids).decode()
    return f"{packed}.{cursor}"


def _decode_search_cursor(page: PageParams) -> tuple[list[UUID], PageParams]:
    # The feed wrapper has already authenticated these bytes.
    if page.cursor is None or "." not in page.cursor:
        return [], page
    packed, cursor = page.cursor.split(".", 1)
    ids = base64.urlsafe_b64decode(packed)
    width = len(UUID(int=0).bytes)
    return [
        UUID(bytes=ids[offset : offset + width]) for offset in range(0, len(ids), width)
    ], PageParams(page.size, cursor)


def lexical_search(
    scope: Select[tuple[Listing]], q: str
) -> tuple[Select[tuple[Listing]], ColumnElement[bool], ColumnElement[float]]:
    """Match bilingual titles, descriptions and skill tags."""
    terms = func.plainto_tsquery("russian", q).op("||")(
        func.plainto_tsquery("english", q)
    )
    query = scope.outerjoin(Skill, Skill.listing_id == Listing.id)
    search_vector = Listing.search_vector.op("||")(
        func.coalesce(Skill.tags_search_vector, literal_column("''::tsvector"))
    )
    lexical_match = or_(
        Listing.search_vector.op("@@")(terms),
        and_(Skill.tags != [], search_vector.op("@@")(terms)),
    )
    rank = func.ts_rank_cd(search_vector, terms)
    return query, lexical_match, rank


async def search_query(  # noqa: PLR0913, PLR0917
    session: AsyncSession,
    sessions: async_sessionmaker[AsyncSession],
    scope: Select[tuple[Listing]],
    settings: Settings,
    user_id: UUID,
    q: str,
    page: PageParams,
    snapshot: datetime,
) -> tuple[Select[Any], PageParams, list[UUID]]:
    query, lexical_match, rank = lexical_search(scope, q)
    order = (rank.desc(), Listing.created_at.desc(), Listing.id.desc())

    promoted, params = _decode_search_cursor(page)
    include_semantic = bool(q and embedding_model(settings))
    if include_semantic and page.cursor is None:
        semantic = await _semantic_candidates(
            session, sessions, scope, settings, user_id, q
        )
        if semantic:
            lexical = list(
                await session.scalars(
                    query.with_only_columns(Listing.id)
                    .where(lexical_match)
                    .order_by(*order)
                    .limit(settings.listing_search_candidates)
                )
            )
            promoted = _fuse(lexical, semantic, settings.listing_search_rrf_k)
    elif include_semantic and promoted:
        # Paging reuses the first page's ranks. Only current consent permits
        # including semantic-only matches from that page's candidate set.
        include_semantic = await ai_provider_allowed(session, user_id)

    if promoted:
        if include_semantic:
            semantic_match: ColumnElement[bool] = Listing.id.in_(promoted)
            if page.cursor is not None:
                semantic_match = and_(semantic_match, Listing.updated_at <= snapshot)
            lexical_match = or_(lexical_match, semantic_match)
        position = func.array_position(literal(promoted, ARRAY(PG_UUID())), Listing.id)
        query = query.order_by(func.coalesce(position, len(promoted) + 1))
    return (
        query.where(lexical_match)
        .order_by(*order)
        .options(contains_eager(Listing.skill)),
        params,
        promoted,
    )
