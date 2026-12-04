"""Versioned official documents and the searchable fragment index."""

from datetime import datetime
from uuid import UUID

from pgvector.sqlalchemy import HALFVEC
from sqlalchemy import (
    CheckConstraint,
    Computed,
    ForeignKey,
    Index,
    Integer,
    UniqueConstraint,
)
from sqlalchemy.dialects.postgresql import TSVECTOR
from sqlalchemy.orm import Mapped, mapped_column

from campus.core.db import Entity
from campus.modules.ai import INDEX_DIMENSIONS

FRAGMENT_FTS = (
    "setweight(to_tsvector('russian', text) || "
    "to_tsvector('english', text), 'A') || "
    "setweight(to_tsvector('russian', context) || "
    "to_tsvector('english', context), 'B')"
)


class ReferenceDocument(Entity):
    __tablename__ = "reference_document"

    current_version: Mapped[int] = mapped_column(Integer, default=0)
    deleted: Mapped[bool] = mapped_column(default=False)


class ReferenceUpload(Entity):
    __tablename__ = "reference_upload"
    __table_args__ = (
        Index("ix_reference_upload_document_id", "document_id"),
        Index("ix_reference_upload_expires_at", "expires_at"),
        UniqueConstraint("document_id", "version"),
    )

    document_id: Mapped[UUID] = mapped_column(
        ForeignKey("reference_document.id", ondelete="CASCADE")
    )
    uploader_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("identity_user.id", ondelete="SET NULL")
    )
    title: Mapped[str]
    expires_at: Mapped[datetime]
    version: Mapped[int | None]
    media_type: Mapped[str | None]
    staging_cleaned: Mapped[bool] = mapped_column(default=False)

    @property
    def staging_key(self) -> str:
        return f"reference/{self.document_id}/{self.id}/upload"

    @property
    def source_key(self) -> str:
        return f"reference/{self.document_id}/{self.id}/source"


class ReferenceFragment(Entity):
    __tablename__ = "reference_fragment"
    __table_args__ = (
        CheckConstraint(
            "(upload_id IS NOT NULL AND topic_id IS NULL AND topic_digest IS NULL) OR "
            "(upload_id IS NULL AND topic_id IS NOT NULL AND topic_digest IS NOT NULL)",
            name="source",
        ),
        UniqueConstraint("upload_id", "position"),
        UniqueConstraint("topic_id", "position"),
        Index("ix_reference_fragment_tsv", "tsv", postgresql_using="gin"),
    )

    upload_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("reference_upload.id", ondelete="CASCADE")
    )
    topic_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("publication.id", ondelete="CASCADE")
    )
    topic_digest: Mapped[str | None]
    position: Mapped[int]
    context: Mapped[str] = mapped_column(default="")
    text: Mapped[str]
    tsv: Mapped[str] = mapped_column(TSVECTOR, Computed(FRAGMENT_FTS, persisted=True))
    embedding: Mapped[list[float] | None] = mapped_column(HALFVEC(INDEX_DIMENSIONS))
    embedding_model: Mapped[str | None]
    embedding_attempt_at: Mapped[datetime | None]
