"""Index dashboard sources and keep the token split for settled AI requests."""

import sqlalchemy as sa
from alembic import op

revision = "139a00000001"
down_revision = "128a00000001"
branch_labels = None
depends_on = None

INDEXES = (
    ("ix_identity_user_created_at", "identity_user", "created_at"),
    ("ix_listing_interaction_completed_at", "listing_interaction", "completed_at"),
    ("ix_moderation_dispute_resolved_at", "moderation_dispute", "resolved_at"),
    (
        "ix_moderation_complaint_case_decided_at",
        "moderation_complaint_case",
        "decided_at",
    ),
    ("ix_moderation_appeal_decided_at", "moderation_appeal", "decided_at"),
    ("ix_ai_assistant_action_created_at", "ai_assistant_action", "created_at"),
)


def upgrade() -> None:
    op.create_table(
        "identity_sign_in_activity",
        sa.Column("user_id", sa.Uuid(), primary_key=True),
        sa.Column("occurred_at", sa.DateTime(timezone=True), primary_key=True),
        sa.ForeignKeyConstraint(["user_id"], ["identity_user.id"], ondelete="CASCADE"),
    )
    op.create_index(
        "ix_identity_sign_in_activity_occurred_at",
        "identity_sign_in_activity",
        ["occurred_at"],
    )
    op.execute(
        """
        INSERT INTO identity_sign_in_activity (user_id, occurred_at)
        SELECT user_id, created_at FROM identity_session
        UNION
        SELECT session.user_id, token.used_at FROM identity_refresh_token AS token
        JOIN identity_session AS session ON session.id = token.session_id
        WHERE token.used_at IS NOT NULL
        UNION
        SELECT id, last_sign_in_at FROM identity_user WHERE last_sign_in_at IS NOT NULL
        """
    )

    op.create_table(
        "ai_request_charge",
        sa.Column("id", sa.BigInteger(), primary_key=True),
        sa.Column("requested_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("embedding", sa.Boolean(), nullable=False),
        sa.Column("input_tokens", sa.Integer(), nullable=False),
        sa.Column("output_tokens", sa.Integer(), nullable=False),
        sa.Column("unallocated_tokens", sa.Integer(), nullable=False),
        sa.CheckConstraint(
            "input_tokens >= 0 AND output_tokens >= 0 AND unallocated_tokens >= 0",
            name=op.f("ck_ai_request_charge_nonnegative"),
        ),
    )
    op.create_index(
        "ix_ai_request_charge_requested_at", "ai_request_charge", ["requested_at"]
    )

    for name, table, column in INDEXES:
        op.create_index(name, table, [column])
    op.create_index(
        "ix_listing_event_interaction_time",
        "listing_event",
        ["created_at"],
        postgresql_where=sa.text("interaction_id IS NOT NULL"),
    )
    op.create_index(
        "ix_listing_event_offline_qr",
        "listing_event",
        ["interaction_id"],
        postgresql_where=sa.text("offline_qr"),
    )


def downgrade() -> None:
    op.drop_index("ix_listing_event_offline_qr", table_name="listing_event")
    op.drop_index("ix_listing_event_interaction_time", table_name="listing_event")
    for name, table, _ in reversed(INDEXES):
        op.drop_index(name, table_name=table)
    op.drop_index("ix_ai_request_charge_requested_at", table_name="ai_request_charge")
    op.drop_table("ai_request_charge")
    op.drop_table("identity_sign_in_activity")
