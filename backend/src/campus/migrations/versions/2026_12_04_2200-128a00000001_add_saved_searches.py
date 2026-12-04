"""Store saved searches and index new listing publications."""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects.postgresql import JSONB

revision = "128a00000001"
down_revision = "5dc3a2e14262"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "listing_saved_search",
        sa.Column(
            "id", sa.Uuid(), server_default=sa.text("uuidv7()"), primary_key=True
        ),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("name", sa.String(120), nullable=False),
        sa.Column("filters", JSONB(), nullable=False),
        sa.Column("member_only", sa.Boolean(), nullable=False),
        sa.Column("last_checked_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(["user_id"], ["identity_user.id"], ondelete="CASCADE"),
    )
    op.create_index(
        "ix_listing_saved_search_user_id", "listing_saved_search", ["user_id"]
    )
    op.create_index(
        "ix_listing_saved_search_last_checked_at",
        "listing_saved_search",
        ["last_checked_at"],
    )
    op.create_index(
        "ix_listing_event_publication_time",
        "listing_event",
        ["created_at", "listing_id"],
        postgresql_where=sa.text("action = 'published'"),
    )


def downgrade() -> None:
    op.drop_index("ix_listing_event_publication_time", table_name="listing_event")
    op.drop_table("listing_saved_search")
