"""Store Telegram account links and launch replay protection.

Revision ID: 5dc3a2e14262
Revises: 133a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "5dc3a2e14262"
down_revision = "133a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "identity_telegram_link",
        sa.Column(
            "user_id",
            sa.Uuid(),
            sa.ForeignKey("identity_user.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column("telegram_user_id", sa.BigInteger(), nullable=False, unique=True),
        sa.Column("linked_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_table(
        "identity_telegram_launch_use",
        sa.Column("signature_hash", sa.LargeBinary(), primary_key=True),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index(
        "ix_identity_telegram_launch_use_expires_at",
        "identity_telegram_launch_use",
        ["expires_at"],
    )


def downgrade() -> None:
    op.drop_table("identity_telegram_launch_use")
    op.drop_table("identity_telegram_link")
