"""Readable topics and replies, with current consent-gated embeddings."""

from datetime import datetime
from typing import Any
from uuid import UUID

from pgvector.sqlalchemy import HALFVEC
from sqlalchemy import (
    CheckConstraint,
    ColumnElement,
    ForeignKey,
    Select,
    and_,
    func,
    literal_column,
    select,
    true,
    union_all,
)
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import Mapped, mapped_column

from campus.core.db import Base
from campus.core.search import bilingual_terms
from campus.modules.ai import INDEX_DIMENSIONS
from campus.modules.identity import ai_provider_granted
from campus.modules.publications import (
    ForumSection,
    PostStatus,
    Publication,
    PublicationComment,
    visible_sections,
)

type ForumRow = tuple[UUID, UUID, UUID | None, UUID | None, str, str, str, str]


class ForumEmbedding(Base):
    __tablename__ = "forum_embedding"
    __table_args__ = (
        CheckConstraint("id = coalesce(comment_id, topic_id)", name="source"),
        CheckConstraint(
            f"dimensions BETWEEN 1 AND {INDEX_DIMENSIONS}", name="dimensions"
        ),
    )

    id: Mapped[UUID] = mapped_column(primary_key=True)
    topic_id: Mapped[UUID] = mapped_column(
        ForeignKey("publication.id", ondelete="CASCADE"), index=True
    )
    comment_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("publication_comment.id", ondelete="CASCADE"), index=True
    )
    text_hash: Mapped[bytes]
    model: Mapped[str]
    dimensions: Mapped[int | None]
    embedding: Mapped[list[float] | None] = mapped_column(HALFVEC(INDEX_DIMENSIONS))
    attempted_at: Mapped[datetime]
    indexed_at: Mapped[datetime | None]


def forum_documents(
    visibility: ColumnElement[bool] | None = None,
) -> Select[ForumRow]:
    title = func.coalesce(Publication.title, "")
    body = func.coalesce(Publication.body, "")
    scope = (
        Publication.status == PostStatus.PUBLISHED,
        visibility if visibility is not None else true(),
    )
    topics: Select[Any] = (
        select(
            Publication.id.label("id"),
            Publication.id.label("topic_id"),
            literal_column("NULL::uuid").label("comment_id"),
            Publication.author_id.label("author_id"),
            title.label("title"),
            body.label("snippet"),
            (title + "\n\n" + body).label("document"),
            Publication.forum_search_vector.label("tsv"),
        )
        .join(ForumSection, ForumSection.id == Publication.forum_section_id)
        .where(*scope)
    )
    replies = (
        select(
            PublicationComment.id,
            Publication.id,
            PublicationComment.id,
            PublicationComment.author_id,
            title,
            func.coalesce(PublicationComment.body, ""),
            func.coalesce(PublicationComment.body, ""),
            PublicationComment.forum_search_vector,
        )
        .join(Publication, Publication.id == PublicationComment.publication_id)
        .join(ForumSection, ForumSection.id == Publication.forum_section_id)
        .where(*scope, PublicationComment.status == PostStatus.PUBLISHED)
    )
    sources = union_all(topics, replies).subquery()
    return select(*sources.c)


def document_hash(text: ColumnElement[str]) -> ColumnElement[bytes]:
    return func.sha256(func.convert_to(text, "UTF8"))


async def forum_search(
    session: AsyncSession, user_id: UUID, q: str, model: str
) -> Select[Any]:
    sources = forum_documents(await visible_sections(session, user_id)).subquery()
    terms = bilingual_terms(q)
    return select(
        sources.c.id,
        sources.c.id.label("match_id"),
        sources.c.title,
        sources.c.snippet,
        sources.c.topic_id,
        sources.c.tsv.bool_op("@@")(terms).label("lexical"),
        func.ts_rank_cd(sources.c.tsv, terms).label("rank"),
        ForumEmbedding.embedding,
        ForumEmbedding.dimensions,
        ForumEmbedding.indexed_at,
    ).outerjoin(
        ForumEmbedding,
        and_(
            ForumEmbedding.id == sources.c.id,
            ForumEmbedding.model == model,
            ForumEmbedding.text_hash == document_hash(sources.c.document),
            ai_provider_granted(sources.c.author_id),
        ),
    )
