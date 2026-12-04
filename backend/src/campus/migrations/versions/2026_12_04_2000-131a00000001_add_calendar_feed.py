"""Persist the digest of each user's calendar subscription."""

import sqlalchemy as sa
from alembic import op

revision = "131a00000001"
down_revision = "138a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "listing_calendar_feed",
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("token_digest", sa.LargeBinary(32), nullable=False),
        sa.Column("generation", sa.Uuid(), nullable=False),
        sa.ForeignKeyConstraint(["user_id"], ["identity_user.id"], ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("user_id"),
        sa.UniqueConstraint("token_digest"),
    )


def downgrade() -> None:
    op.drop_table("listing_calendar_feed")
