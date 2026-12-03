"""Add reversible moderation measures and manual obligations.

Revision ID: 968f6567e7d5
Revises: 5ab5814f792e
"""

import sqlalchemy as sa
from alembic import op

revision = "968f6567e7d5"
down_revision = "5ab5814f792e"
branch_labels = None
depends_on = None

BLOCK = "moderation_account_block"
OBLIGATION = "moderation_sanction_obligation"


def upgrade() -> None:
    op.create_table(
        BLOCK,
        sa.Column(
            "id", sa.Uuid(), server_default=sa.text("uuidv7()"), primary_key=True
        ),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column(
            "user_id", sa.Uuid(), sa.ForeignKey("identity_user.id"), nullable=False
        ),
        sa.Column(
            "actor_id", sa.Uuid(), sa.ForeignKey("identity_user.id"), nullable=False
        ),
        sa.Column("decision_id", sa.Uuid(), nullable=False, unique=True),
        sa.Column("reason", sa.String(1000), nullable=False),
        sa.Column("ends_at", sa.DateTime(timezone=True)),
        sa.Column("lifted_at", sa.DateTime(timezone=True)),
        sa.CheckConstraint(
            "ends_at IS NULL OR ends_at > created_at", name="future_end"
        ),
        sa.CheckConstraint("char_length(btrim(reason)) > 0", name="reason_not_empty"),
    )
    op.create_index(
        "ix_moderation_account_block_user", BLOCK, ["user_id", "created_at"]
    )
    op.create_table(
        OBLIGATION,
        sa.Column(
            "id", sa.Uuid(), server_default=sa.text("uuidv7()"), primary_key=True
        ),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("decision_id", sa.Uuid(), nullable=False),
        sa.Column("listing_id", sa.Uuid(), nullable=False),
        sa.Column("interaction_id", sa.Uuid()),
        sa.Column("kind", sa.String(16), nullable=False),
        sa.CheckConstraint("kind IN ('paid_purchase','issued_loan')", name="kind"),
    )
    op.create_index(
        "ix_moderation_sanction_obligation_decision_id", OBLIGATION, ["decision_id"]
    )
    op.add_column(
        "listing_interaction",
        sa.Column("moderation_pending_at", sa.DateTime(timezone=True)),
    )
    op.add_column("listing", sa.Column("moderation_decision_id", sa.Uuid()))
    op.add_column("reputation_review", sa.Column("moderation_decision_id", sa.Uuid()))


def downgrade() -> None:
    op.drop_column("reputation_review", "moderation_decision_id")
    op.drop_column("listing", "moderation_decision_id")
    op.drop_column("listing_interaction", "moderation_pending_at")
    op.drop_table(OBLIGATION)
    op.drop_table(BLOCK)
