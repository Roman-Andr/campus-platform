"""group notifications

Revision ID: 88a000000001
Revises: 428a00000001
"""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision = "88a000000001"
down_revision = "428a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "notification",
        sa.Column("event_count", sa.BigInteger(), server_default="1", nullable=False),
    )
    op.create_check_constraint(
        op.f("ck_notification_event_count_positive"), "notification", "event_count >= 1"
    )
    op.create_table(
        "notification_pending_group",
        sa.Column("id", sa.Uuid(), nullable=False),
        sa.Column("recipient_id", sa.Uuid(), nullable=False),
        sa.Column("first_event_id", sa.Uuid(), nullable=False),
        sa.Column("type", sa.String(80), nullable=False),
        sa.Column("object_id", sa.Uuid(), nullable=False),
        sa.Column("window_start", sa.DateTime(timezone=True), nullable=False),
        sa.Column("window_end", sa.DateTime(timezone=True), nullable=False),
        sa.Column("occurred_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("text", postgresql.JSONB(), nullable=False),
        sa.Column("params", postgresql.JSONB(), nullable=False),
        sa.Column("event_count", sa.BigInteger(), nullable=False),
        sa.CheckConstraint(
            "event_count >= 1",
            name=op.f("ck_notification_pending_group_event_count_positive"),
        ),
        sa.ForeignKeyConstraint(
            ["recipient_id"],
            ["notification_inbox.user_id"],
            name=op.f("fk_notification_pending_group_recipient_id_notification_inbox"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_notification_pending_group")),
    )
    op.create_index(
        "ix_notification_pending_group_lookup",
        "notification_pending_group",
        ["recipient_id", "type", "object_id", "window_start"],
    )
    op.create_table(
        "notification_grouped_event",
        sa.Column("recipient_id", sa.Uuid(), nullable=False),
        sa.Column("event_id", sa.Uuid(), nullable=False),
        sa.ForeignKeyConstraint(
            ["recipient_id"],
            ["notification_inbox.user_id"],
            name=op.f("fk_notification_grouped_event_recipient_id_notification_inbox"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint(
            "recipient_id", "event_id", name=op.f("pk_notification_grouped_event")
        ),
    )


def downgrade() -> None:
    op.drop_table("notification_grouped_event")
    op.drop_table("notification_pending_group")
    op.drop_constraint(
        op.f("ck_notification_event_count_positive"), "notification", type_="check"
    )
    op.drop_column("notification", "event_count")
