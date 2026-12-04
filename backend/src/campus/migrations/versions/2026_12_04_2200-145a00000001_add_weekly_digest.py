"""Store weekly digest receipts and per-channel preferences."""

import sqlalchemy as sa
from alembic import op

revision = "145a00000001"
down_revision = "153a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "notification_settings",
        sa.Column("digest_in_app", sa.Boolean(), server_default="true", nullable=False),
    )
    op.add_column(
        "notification_settings",
        sa.Column("digest_email", sa.Boolean(), server_default="true", nullable=False),
    )
    op.add_column(
        "notification_settings", sa.Column("digest_email_locale", sa.String(2))
    )
    op.create_table(
        "weekly_digest",
        sa.Column("id", sa.Uuid(), primary_key=True, server_default=sa.func.uuidv7()),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column(
            "user_id",
            sa.Uuid(),
            sa.ForeignKey("identity_user.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("week_start", sa.Date(), nullable=False),
        sa.Column("selection_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("event_ids", sa.ARRAY(sa.Uuid()), nullable=False),
        sa.Column("purchase_ids", sa.ARRAY(sa.Uuid()), nullable=False),
        sa.Column("topic_ids", sa.ARRAY(sa.Uuid()), nullable=False),
        sa.Column("email_queued", sa.Boolean(), nullable=False),
        sa.UniqueConstraint("user_id", "week_start"),
    )


def downgrade() -> None:
    op.drop_table("weekly_digest")
    op.drop_column("notification_settings", "digest_email_locale")
    op.drop_column("notification_settings", "digest_email")
    op.drop_column("notification_settings", "digest_in_app")
