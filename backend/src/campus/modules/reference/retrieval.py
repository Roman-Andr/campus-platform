"""Search current, readable reference fragments."""

import re
from dataclasses import dataclass
from enum import StrEnum
from typing import Any
from uuid import UUID

from pydantic import BaseModel
from sqlalchemy import (
    ColumnElement,
    Row,
    Select,
    and_,
    case,
    func,
    literal_column,
    or_,
    select,
)
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Settings
from campus.modules.publications import ForumSection, visible_sections
from campus.modules.reference.models import ReferenceFragment
from campus.modules.reference.sources import (
    current_upload,
    join_live_sources,
    solved_topics,
    topic_authors_granted,
)


class ReferenceSource(StrEnum):
    OFFICIAL = "official"
    COMMUNITY = "community"


class ReferenceCitation(BaseModel):
    id: UUID
    source: ReferenceSource
    title: str
    text: str
    version: int | None = None
    topic_id: UUID | None = None


@dataclass(frozen=True, slots=True)
class Match:
    citation: ReferenceCitation
    context: str
    source_users: frozenset[UUID] | None


type FragmentRow = tuple[
    UUID, UUID | None, str, str, str, int | None, UUID | None, UUID | None, bool
]


async def readable_fragments(
    session: AsyncSession, user_id: UUID
) -> Select[FragmentRow]:
    uploads = current_upload()
    topics = solved_topics()
    query = select(
        ReferenceFragment.id,
        ReferenceFragment.topic_id,
        ReferenceFragment.text,
        ReferenceFragment.context,
        func.coalesce(uploads.c.title, topics.c.title).label("title"),
        uploads.c.version,
        topics.c.question_author,
        topics.c.answer_author,
        topic_authors_granted(topics).label("forum_granted"),
    )
    return (
        join_live_sources(query, uploads, topics)
        .outerjoin(ForumSection, ForumSection.id == topics.c.forum_section_id)
        .where(
            or_(
                uploads.c.id.is_not(None),
                and_(
                    topics.c.id.is_not(None), await visible_sections(session, user_id)
                ),
            )
        )
    )


async def current_official_fragments(
    session: AsyncSession, fragment_ids: set[UUID]
) -> dict[UUID, tuple[UUID, str]]:
    """Return document IDs and original text only for live official fragments."""
    uploads = current_upload()
    current = await session.execute(
        select(ReferenceFragment.id, uploads.c.document_id, ReferenceFragment.text)
        .join(uploads, ReferenceFragment.upload_id == uploads.c.id)
        .where(
            ReferenceFragment.id.in_(fragment_ids),
            ReferenceFragment.topic_id.is_(None),
        )
    )
    return {row.id: (row.document_id, row.text) for row in current}


def to_match(row: Row[FragmentRow]) -> Match:
    return Match(
        citation=ReferenceCitation(
            id=row.id,
            source=ReferenceSource.COMMUNITY
            if row.topic_id
            else ReferenceSource.OFFICIAL,
            title=row.title,
            text=row.text,
            version=row.version,
            topic_id=row.topic_id,
        ),
        context=row.context,
        source_users=(
            (
                frozenset({row.question_author, row.answer_author})
                if row.forum_granted
                else None
            )
            if row.topic_id
            else frozenset()
        ),
    )


@dataclass(frozen=True, slots=True)
class QueryVector:
    model: str
    values: list[float]


def usable_embedding(
    model: str, forum_granted: ColumnElement[bool]
) -> ColumnElement[bool]:
    return and_(
        ReferenceFragment.embedding_model == model,
        or_(ReferenceFragment.topic_id.is_(None), forum_granted),
    )


def reference_ranking(
    question: str, settings: Settings
) -> tuple[ColumnElement[bool], ColumnElement[float]]:
    tokens = list(dict.fromkeys(re.findall(r"[^\W_]+", question.lower())))
    terms = " OR ".join(
        f'"{term}"' for term in tokens[: settings.reference_query_terms]
    )
    words = func.websearch_to_tsquery(literal_column("'russian'"), terms).op("||")(
        func.websearch_to_tsquery(literal_column("'english'"), terms)
    )
    rank = func.ts_rank(ReferenceFragment.tsv, words, 32)
    lexical = ReferenceFragment.tsv.bool_op("@@")(words) & (
        rank >= settings.reference_lexical_threshold
    )
    return lexical, rank


async def search(
    session: AsyncSession,
    query: Select[FragmentRow],
    question: str,
    settings: Settings,
    vector: QueryVector | None = None,
) -> list[Match]:
    lexical, rank = reference_ranking(question, settings)
    relevant: ColumnElement[bool] = lexical
    score: ColumnElement[float] = rank
    if vector is not None:
        similarity = 1 - ReferenceFragment.embedding.cosine_distance(vector.values)
        semantic = usable_embedding(
            vector.model, query.selected_columns.forum_granted
        ) & (similarity >= settings.reference_semantic_threshold)
        relevant = or_(lexical, semantic)

        score = rank + case((semantic, similarity), else_=0)
    rows = await session.execute(
        query.where(relevant)
        .order_by(score.desc(), ReferenceFragment.id)
        .limit(settings.reference_result_limit)
    )
    return [to_match(row) for row in rows]


async def reference_search(
    session: AsyncSession, user_id: UUID, q: str, model: str, settings: Settings
) -> Select[Any]:
    query = await readable_fragments(session, user_id)
    cols = query.selected_columns
    lexical, rank = reference_ranking(q, settings)
    usable = usable_embedding(model, cols.forum_granted)
    return query.with_only_columns(
        cols.id,
        cols.id.label("match_id"),
        cols.title,
        cols.text.label("snippet"),
        cols.topic_id,
        lexical.label("lexical"),
        rank.label("rank"),
        case((usable, ReferenceFragment.embedding)).label("embedding"),
        literal_column("NULL::integer").label("dimensions"),
        case((usable, ReferenceFragment.embedding_attempt_at)).label("indexed_at"),
        maintain_column_froms=True,
    )
