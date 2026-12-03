"""Add live AI settings and daily service usage.

Revision ID: 117a00000001
Revises: 111a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "117a00000001"
down_revision = "111a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "ai_policy",
        sa.Column("id", sa.Integer(), nullable=False),
        sa.Column("version", sa.Integer(), nullable=False, server_default=sa.text("0")),
        sa.Column(
            "enabled", sa.Boolean(), nullable=False, server_default=sa.text("true")
        ),
        sa.Column("daily_requests", sa.Integer()),
        sa.Column("daily_tokens", sa.BigInteger()),
        sa.Column("monthly_tokens", sa.BigInteger()),
        sa.Column("embedding_reserve", sa.BigInteger()),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_ai_policy")),
        sa.CheckConstraint("id = 1", name=op.f("ck_ai_policy_singleton")),
        sa.CheckConstraint(
            "daily_requests > 0 AND daily_tokens > 0 AND monthly_tokens > 0 AND "
            "embedding_reserve >= 0 AND embedding_reserve <= monthly_tokens",
            name=op.f("ck_ai_policy_valid_quotas"),
        ),
    )
    op.execute("INSERT INTO ai_policy (id) VALUES (1)")
    op.create_table(
        "ai_service_daily_usage",
        sa.Column("day", sa.Date(), nullable=False),
        sa.Column(
            "chat_tokens", sa.BigInteger(), nullable=False, server_default=sa.text("0")
        ),
        sa.Column(
            "embedding_tokens",
            sa.BigInteger(),
            nullable=False,
            server_default=sa.text("0"),
        ),
        sa.PrimaryKeyConstraint("day", name=op.f("pk_ai_service_daily_usage")),
        sa.CheckConstraint(
            "chat_tokens >= 0 AND embedding_tokens >= 0",
            name=op.f("ck_ai_service_daily_usage_nonnegative"),
        ),
    )


def downgrade() -> None:
    op.drop_table("ai_service_daily_usage")
    op.drop_table("ai_policy")
