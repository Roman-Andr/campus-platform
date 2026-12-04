"""Store subscriptions to community and personal pages."""

import sqlalchemy as sa
from alembic import op

revision = "629a00000001"
down_revision = "139a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "community_page_subscription",
        sa.Column(
            "page_id",
            sa.Uuid(),
            sa.ForeignKey("community_page.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column(
            "user_id",
            sa.Uuid(),
            sa.ForeignKey("identity_user.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index(
        "ix_community_page_subscription_user_id_page_id",
        "community_page_subscription",
        ["user_id", "page_id"],
    )


def downgrade() -> None:
    op.drop_table("community_page_subscription")
