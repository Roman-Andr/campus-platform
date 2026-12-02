"""Record used affiliation codes and appeals.

Revision ID: 428a00000001
Revises: 80a000000001
"""

import sqlalchemy as sa
from alembic import op

revision = "428a00000001"
down_revision = "80a000000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("identity_affiliation", sa.Column("revocation_audit_id", sa.Uuid()))
    op.create_table(
        "profile_used_affiliation_nonce",
        sa.Column("nonce", sa.Uuid(), nullable=False),
        sa.PrimaryKeyConstraint("nonce"),
    )
    op.create_table(
        "moderation_appeal",
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("decision_id", sa.Uuid(), nullable=False),
        sa.Column("target", sa.String(32), nullable=False),
        sa.Column("appellant_id", sa.Uuid(), nullable=False),
        sa.Column("reason", sa.String(1000), nullable=False),
        sa.Column("outcome", sa.String(9)),
        sa.Column("reviewer_id", sa.Uuid()),
        sa.Column("decided_at", sa.DateTime(timezone=True)),
        sa.Column("decision_reason", sa.String(1000)),
        sa.CheckConstraint(
            "(outcome IS NULL AND reviewer_id IS NULL AND decided_at IS NULL"
            " AND decision_reason IS NULL) OR"
            " (outcome IN ('upheld', 'dismissed') AND outcome IS NOT NULL"
            " AND reviewer_id IS NOT NULL AND decided_at IS NOT NULL"
            " AND decision_reason IS NOT NULL)",
            name=op.f("ck_moderation_appeal_decision"),
        ),
        sa.ForeignKeyConstraint(
            ["appellant_id"], ["identity_user.id"], ondelete="CASCADE"
        ),
        sa.ForeignKeyConstraint(
            ["reviewer_id"], ["identity_user.id"], ondelete="RESTRICT"
        ),
        sa.PrimaryKeyConstraint("id"),
        sa.UniqueConstraint("decision_id"),
    )
    op.create_index(
        "ix_moderation_appeal_appellant_id", "moderation_appeal", ["appellant_id"]
    )


def downgrade() -> None:
    op.drop_index("ix_moderation_appeal_appellant_id", table_name="moderation_appeal")
    op.drop_table("moderation_appeal")
    op.drop_table("profile_used_affiliation_nonce")
    op.drop_column("identity_affiliation", "revocation_audit_id")
