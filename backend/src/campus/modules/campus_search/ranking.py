"""Bounded RRF ranks and access checks across search pages."""

from dataclasses import dataclass
from datetime import datetime
from typing import Any
from uuid import UUID

from sqlalchemy import ColumnElement, func, or_, select, tuple_
from sqlalchemy.dialects.postgresql import distinct_on
from sqlalchemy.exc import DBAPIError
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.sql.selectable import Subquery

from campus.core.config import Settings
from campus.core.search import reciprocal_rank
from campus.modules.ai import Embedding, index_vector


@dataclass(frozen=True, slots=True)
class Candidate:
    id: UUID
    match_id: UUID
    semantic_only: bool


async def _best_matches(
    session: AsyncSession,
    documents: Subquery,
    score: ColumnElement[float],
    limit: int,
    criteria: ColumnElement[bool],
) -> dict[UUID, UUID]:
    score = score.label("score")
    matches = (
        select(documents.c.id, documents.c.match_id, score)
        .where(criteria)
        .ext(distinct_on(documents.c.id))
        .order_by(documents.c.id, score.desc(), documents.c.match_id)
        .subquery()
    )
    rows = await session.execute(
        select(matches.c.id, matches.c.match_id)
        .order_by(matches.c.score.desc(), matches.c.id)
        .limit(limit)
    )
    return {row.id: row.match_id for row in rows}


async def _semantic_matches(
    session: AsyncSession,
    documents: Subquery,
    settings: Settings,
    embedding: Embedding,
    min_similarity: float,
) -> dict[UUID, UUID]:
    vector = index_vector(embedding.vector)
    if vector is None:
        return {}
    score = 1 - documents.c.embedding.cosine_distance(vector)
    dimensions = documents.c.dimensions
    eligible = (score >= min_similarity) & or_(
        dimensions.is_(None), dimensions == len(embedding.vector)
    )
    timeout = f"{settings.listing_search_vector_sql_timeout_ms}ms"
    savepoint = await session.begin_nested()
    try:
        await session.scalar(
            select(func.set_config("statement_timeout", timeout, True))
        )
        return await _best_matches(
            session, documents, score, settings.campus_search_candidates, eligible
        )
    except DBAPIError as error:
        if getattr(error.orig, "sqlstate", None) == "57014":
            return {}
        raise
    finally:
        await savepoint.rollback()


async def ranked_candidates(
    session: AsyncSession,
    documents: Subquery,
    settings: Settings,
    embedding: Embedding | None,
    min_similarity: float,
) -> list[Candidate]:
    limit = settings.campus_search_candidates
    lexical = await _best_matches(
        session, documents, documents.c.rank, limit, documents.c.lexical
    )
    semantic = (
        await _semantic_matches(session, documents, settings, embedding, min_similarity)
        if embedding is not None
        else {}
    )
    if not semantic:
        return [Candidate(item, tag, False) for item, tag in lexical.items()]
    ordered = reciprocal_rank(
        list(lexical), list(semantic), settings.listing_search_rrf_k
    )
    return [
        Candidate(item, lexical[item], False)
        if item in lexical
        else Candidate(item, semantic[item], True)
        for item in ordered[:limit]
    ]


async def live_results(
    session: AsyncSession,
    documents: Subquery,
    candidates: list[Candidate],
    snapshot: datetime,
    allow_semantic: bool,
) -> dict[UUID, Any]:
    if not candidates:
        return {}
    keys = tuple_(documents.c.id, documents.c.match_id)
    all_keys = [(item.id, item.match_id) for item in candidates]
    semantic_keys = [
        (item.id, item.match_id)
        for item in candidates
        if item.semantic_only and allow_semantic
    ]
    matches: ColumnElement[bool] = documents.c.lexical
    if semantic_keys:
        matches = matches | (
            keys.in_(semantic_keys)
            & documents.c.embedding.is_not(None)
            & (documents.c.indexed_at <= snapshot)
        )
    rows = await session.execute(
        select(
            documents.c.id, documents.c.title, documents.c.snippet, documents.c.topic_id
        ).where(keys.in_(all_keys), matches)
    )
    return {row.id: row for row in rows}
