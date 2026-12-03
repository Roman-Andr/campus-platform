"""Add listing embeddings and the active search model.

Revision ID: 112a00000001
Revises: 111a00000001
"""

import sqlalchemy as sa
from alembic import op
from pgvector.sqlalchemy import HALFVEC

revision = "112a00000001"
down_revision = "111a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "listing_embedding",
        sa.Column("listing_id", sa.Uuid(), nullable=False),
        sa.Column("model", sa.String(), nullable=False),
        sa.Column("dimensions", sa.Integer(), nullable=False),
        sa.Column("embedding", HALFVEC(3072), nullable=False),
        sa.Column("text_hash", sa.LargeBinary(), nullable=False),
        sa.Column("indexed_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint(
            "dimensions BETWEEN 1 AND 3072",
            name=op.f("ck_listing_embedding_dimensions"),
        ),
        sa.ForeignKeyConstraint(["listing_id"], ["listing.id"], ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("listing_id", "model"),
    )
    op.create_index(
        "ix_listing_embedding_cosine",
        "listing_embedding",
        ["embedding"],
        postgresql_using="hnsw",
        postgresql_ops={"embedding": "halfvec_cosine_ops"},
    )
    op.create_table(
        "listing_embedding_state",
        sa.Column("id", sa.Integer(), autoincrement=False, nullable=False),
        sa.Column("active_model", sa.String(), nullable=False),
        sa.Column("scan_after", sa.Uuid(), nullable=True),
        sa.CheckConstraint("id = 1", name=op.f("ck_listing_embedding_state_singleton")),
        sa.PrimaryKeyConstraint("id"),
    )


def downgrade() -> None:
    op.drop_table("listing_embedding_state")
    op.drop_table("listing_embedding")
