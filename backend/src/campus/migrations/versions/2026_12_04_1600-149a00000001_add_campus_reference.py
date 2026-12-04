"""Add the campus reference and explicit accepted forum replies."""

from typing import Any

import sqlalchemy as sa
from alembic import op
from pgvector.sqlalchemy import HALFVEC
from sqlalchemy.dialects.postgresql import TSVECTOR

revision = "149a00000001"
down_revision = "153a00000001"
branch_labels = None
depends_on = None


def _identity() -> tuple[sa.Column[Any], ...]:
    return (
        sa.Column("id", sa.Uuid(), primary_key=True, server_default=sa.func.uuidv7()),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
    )


def upgrade() -> None:
    op.add_column("publication", sa.Column("accepted_comment_id", sa.Uuid()))
    op.create_foreign_key(
        op.f("fk_publication_accepted_comment_id"),
        "publication",
        "publication_comment",
        ["accepted_comment_id"],
        ["id"],
        ondelete="SET NULL",
    )
    op.create_table(
        "reference_document",
        *_identity(),
        sa.Column("current_version", sa.Integer(), nullable=False),
        sa.Column("deleted", sa.Boolean(), nullable=False),
    )
    op.create_table(
        "reference_upload",
        *_identity(),
        sa.Column(
            "document_id",
            sa.Uuid(),
            sa.ForeignKey("reference_document.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column(
            "uploader_id",
            sa.Uuid(),
            sa.ForeignKey("identity_user.id", ondelete="SET NULL"),
        ),
        sa.Column("title", sa.String(), nullable=False),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("version", sa.Integer()),
        sa.Column("media_type", sa.String()),
        sa.Column("staging_cleaned", sa.Boolean(), nullable=False),
        sa.UniqueConstraint("document_id", "version"),
    )
    op.create_index(
        "ix_reference_upload_document_id", "reference_upload", ["document_id"]
    )
    op.create_index(
        "ix_reference_upload_expires_at", "reference_upload", ["expires_at"]
    )
    op.create_table(
        "reference_fragment",
        *_identity(),
        sa.Column(
            "upload_id",
            sa.Uuid(),
            sa.ForeignKey("reference_upload.id", ondelete="CASCADE"),
        ),
        sa.Column(
            "topic_id", sa.Uuid(), sa.ForeignKey("publication.id", ondelete="CASCADE")
        ),
        sa.Column("topic_digest", sa.String()),
        sa.Column("position", sa.Integer(), nullable=False),
        sa.Column("context", sa.String(), nullable=False),
        sa.Column("text", sa.String(), nullable=False),
        sa.Column(
            "tsv",
            TSVECTOR(),
            sa.Computed(
                "setweight(to_tsvector('russian', text) || "
                "to_tsvector('english', text), 'A') || "
                "setweight(to_tsvector('russian', context) || "
                "to_tsvector('english', context), 'B')",
                persisted=True,
            ),
            nullable=False,
        ),
        sa.Column("embedding", HALFVEC(3072)),
        sa.Column("embedding_model", sa.String()),
        sa.Column("embedding_attempt_at", sa.DateTime(timezone=True)),
        sa.CheckConstraint(
            "(upload_id IS NOT NULL AND topic_id IS NULL AND topic_digest IS NULL) OR "
            "(upload_id IS NULL AND topic_id IS NOT NULL AND topic_digest IS NOT NULL)",
            name=op.f("ck_reference_fragment_source"),
        ),
        sa.UniqueConstraint("upload_id", "position"),
        sa.UniqueConstraint("topic_id", "position"),
    )
    op.create_index(
        "ix_reference_fragment_tsv",
        "reference_fragment",
        ["tsv"],
        postgresql_using="gin",
    )


def downgrade() -> None:
    op.drop_table("reference_fragment")
    op.drop_table("reference_upload")
    op.drop_table("reference_document")
    op.drop_constraint(
        op.f("fk_publication_accepted_comment_id"), "publication", type_="foreignkey"
    )
    op.drop_column("publication", "accepted_comment_id")
