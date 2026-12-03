"""Persistent vectors and the active listing search model."""

from datetime import datetime
from uuid import UUID

from pgvector.sqlalchemy import HALFVEC
from sqlalchemy import (
    CheckConstraint,
    ColumnElement,
    ForeignKey,
    Index,
    and_,
    func,
    or_,
)
from sqlalchemy.orm import Mapped, mapped_column

from campus.core.db import Base
from campus.modules.listings.models import PERMANENT_KINDS, Listing, ListingStatus

# Accommodate both OpenAI embedding sizes in one cosine index. Zero padding
# preserves cosine distance. Original dimensions still have to match.
INDEX_DIMENSIONS = 3072


class ListingEmbedding(Base):
    __tablename__ = "listing_embedding"
    __table_args__ = (
        CheckConstraint(
            f"dimensions BETWEEN 1 AND {INDEX_DIMENSIONS}", name="dimensions"
        ),
        Index(
            "ix_listing_embedding_cosine",
            "embedding",
            postgresql_using="hnsw",
            postgresql_ops={"embedding": "halfvec_cosine_ops"},
        ),
    )

    listing_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing.id", ondelete="CASCADE"), primary_key=True
    )
    model: Mapped[str] = mapped_column(primary_key=True)
    dimensions: Mapped[int]
    embedding: Mapped[list[float]] = mapped_column(HALFVEC(INDEX_DIMENSIONS))
    text_hash: Mapped[bytes]
    indexed_at: Mapped[datetime]


class ListingEmbeddingState(Base):
    __tablename__ = "listing_embedding_state"
    __table_args__ = (CheckConstraint("id = 1", name="singleton"),)

    id: Mapped[int] = mapped_column(primary_key=True, autoincrement=False)
    active_model: Mapped[str]
    scan_after: Mapped[UUID | None]


def open_listing(at: datetime) -> ColumnElement[bool]:
    return and_(
        Listing.status.in_([ListingStatus.ACTIVE, ListingStatus.BUSY]),
        or_(
            Listing.expires_at > at,
            and_(Listing.kind.in_(PERMANENT_KINDS), Listing.expires_at.is_(None)),
        ),
    )


def listing_text_hash() -> ColumnElement[bytes]:
    return func.sha256(
        func.convert_to(Listing.title + "\n\n" + Listing.description, "UTF8")
    )
