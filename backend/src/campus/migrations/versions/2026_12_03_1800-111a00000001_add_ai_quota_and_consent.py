"""Add AI quota counters and a separate optional consent.

Revision ID: 111a00000001
Revises: 460a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "111a00000001"
down_revision = "460a00000001"
branch_labels = None
depends_on = None

DOCUMENT_CHECK = "ck_identity_document_version_kind_valid"
DOCUMENT_KINDS = (
    "'community_rules', 'privacy_policy', 'personal_data_processing', "
    "'cross_border_transfer'"
)


def _document_kinds(kinds: str) -> None:
    op.drop_constraint(op.f(DOCUMENT_CHECK), "identity_document_version", type_="check")
    op.create_check_constraint(
        op.f(DOCUMENT_CHECK), "identity_document_version", f"kind IN ({kinds})"
    )


def upgrade() -> None:
    _document_kinds(DOCUMENT_KINDS + ", 'ai_provider_transfer'")
    op.create_table(
        "ai_daily_usage",
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("day", sa.Date(), nullable=False),
        sa.Column(
            "requests", sa.Integer(), nullable=False, server_default=sa.text("0")
        ),
        sa.Column(
            "tokens", sa.BigInteger(), nullable=False, server_default=sa.text("0")
        ),
        sa.Column(
            "reserved_tokens",
            sa.BigInteger(),
            nullable=False,
            server_default=sa.text("0"),
        ),
        sa.CheckConstraint(
            "requests >= 0 AND tokens >= 0 AND reserved_tokens >= 0",
            name=op.f("ck_ai_daily_usage_nonnegative"),
        ),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["identity_user.id"],
            name=op.f("fk_ai_daily_usage_user_id_identity_user"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("user_id", "day", name=op.f("pk_ai_daily_usage")),
    )
    op.create_table(
        "ai_monthly_usage",
        sa.Column("month", sa.Date(), nullable=False),
        sa.Column(
            "chat_tokens", sa.BigInteger(), nullable=False, server_default=sa.text("0")
        ),
        sa.Column(
            "embedding_tokens",
            sa.BigInteger(),
            nullable=False,
            server_default=sa.text("0"),
        ),
        sa.Column(
            "chat_reserved",
            sa.BigInteger(),
            nullable=False,
            server_default=sa.text("0"),
        ),
        sa.Column(
            "embedding_reserved",
            sa.BigInteger(),
            nullable=False,
            server_default=sa.text("0"),
        ),
        sa.Column(
            "alerted", sa.Boolean(), nullable=False, server_default=sa.text("false")
        ),
        sa.CheckConstraint(
            "chat_tokens >= 0 AND embedding_tokens >= 0 AND "
            "chat_reserved >= 0 AND embedding_reserved >= 0",
            name=op.f("ck_ai_monthly_usage_nonnegative"),
        ),
        sa.PrimaryKeyConstraint("month", name=op.f("pk_ai_monthly_usage")),
    )


def downgrade() -> None:
    op.drop_table("ai_monthly_usage")
    op.drop_table("ai_daily_usage")
    # The previous schema cannot read this document kind. Remove only its
    # versions and decisions while the Alembic transaction owns the tables.
    op.execute(
        "ALTER TABLE identity_consent_decision DISABLE TRIGGER reject_legal_mutation"
    )
    op.execute("""
        DELETE FROM identity_consent_decision
        WHERE document_id IN (
            SELECT id FROM identity_document_version WHERE kind = 'ai_provider_transfer'
        )
    """)
    op.execute(
        "ALTER TABLE identity_consent_decision ENABLE TRIGGER reject_legal_mutation"
    )
    op.execute(
        "ALTER TABLE identity_document_version DISABLE TRIGGER reject_legal_mutation"
    )
    op.execute(
        "DELETE FROM identity_document_version WHERE kind = 'ai_provider_transfer'"
    )
    op.execute(
        "ALTER TABLE identity_document_version ENABLE TRIGGER reject_legal_mutation"
    )
    _document_kinds(DOCUMENT_KINDS)
