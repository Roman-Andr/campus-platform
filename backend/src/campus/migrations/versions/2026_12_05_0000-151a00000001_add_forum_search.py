"""Add bilingual forum search and scheduled forum embeddings."""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op
from pgvector.sqlalchemy import HALFVEC
from sqlalchemy.dialects.postgresql import TSVECTOR

revision: str = "151a00000001"
down_revision: str | Sequence[str] | None = "149a00000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

SEARCH_COLUMNS = (
    (
        "publication",
        "ix_publication_forum_fts",
        "coalesce(title, '') || ' ' || coalesce(body, '')",
        "forum_section_id IS NOT NULL AND status = 'published'",
    ),
    (
        "publication_comment",
        "ix_publication_comment_forum_fts",
        "coalesce(body, '')",
        "status = 'published'",
    ),
)


def upgrade() -> None:
    for table, index, document, predicate in SEARCH_COLUMNS:
        op.add_column(
            table,
            sa.Column(
                "forum_search_vector",
                TSVECTOR,
                sa.Computed(
                    f"to_tsvector('russian', {document}) || "
                    f"to_tsvector('english', {document})",
                    persisted=True,
                ),
                nullable=False,
            ),
        )
        op.create_index(
            index,
            table,
            ["forum_search_vector"],
            postgresql_using="gin",
            postgresql_where=sa.text(predicate),
        )
    op.create_table(
        "forum_embedding",
        sa.Column("id", sa.Uuid, primary_key=True),
        sa.Column("topic_id", sa.Uuid, nullable=False),
        sa.Column("comment_id", sa.Uuid),
        sa.Column("text_hash", sa.LargeBinary, nullable=False),
        sa.Column("model", sa.String, nullable=False),
        sa.Column("dimensions", sa.Integer),
        sa.Column("embedding", HALFVEC(3072)),
        sa.Column("attempted_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("indexed_at", sa.DateTime(timezone=True)),
        sa.ForeignKeyConstraint(["topic_id"], ["publication.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(
            ["comment_id"], ["publication_comment.id"], ondelete="CASCADE"
        ),
        sa.CheckConstraint("id = coalesce(comment_id, topic_id)", name="source"),
        sa.CheckConstraint("dimensions BETWEEN 1 AND 3072", name="dimensions"),
    )
    op.create_index("ix_forum_embedding_topic_id", "forum_embedding", ["topic_id"])
    op.create_index("ix_forum_embedding_comment_id", "forum_embedding", ["comment_id"])


def downgrade() -> None:
    op.drop_table("forum_embedding")
    for table, index, _, _ in reversed(SEARCH_COLUMNS):
        op.drop_index(index, table_name=table)
        op.drop_column(table, "forum_search_vector")
