"""Shared PostgreSQL text ranking and reciprocal rank fusion."""

from collections import defaultdict
from uuid import UUID

from sqlalchemy import ColumnElement, func, literal_column


def bilingual_vector(document: ColumnElement[str]) -> ColumnElement[str]:
    return func.to_tsvector(literal_column("'russian'::regconfig"), document).op("||")(
        func.to_tsvector(literal_column("'english'::regconfig"), document)
    )


def bilingual_terms(query: str) -> ColumnElement[str]:
    return func.plainto_tsquery(literal_column("'russian'::regconfig"), query).op("||")(
        func.plainto_tsquery(literal_column("'english'::regconfig"), query)
    )


def reciprocal_rank(lexical: list[UUID], semantic: list[UUID], k: int) -> list[UUID]:
    scores: dict[UUID, float] = defaultdict(float)
    for candidates in (lexical, semantic):
        for rank, item in enumerate(candidates, start=1):
            scores[item] += 1 / (k + rank)
    return sorted(scores, key=lambda item: (-scores[item], item))
