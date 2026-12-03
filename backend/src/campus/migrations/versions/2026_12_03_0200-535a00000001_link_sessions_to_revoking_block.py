"""Link sessions to the block that revoked them.

Revision ID: 535a00000001
Revises: 968f6567e7d5
"""

import sqlalchemy as sa
from alembic import op

revision = "535a00000001"
down_revision = "968f6567e7d5"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "identity_session",
        sa.Column(
            "revoked_by_block_id",
            sa.Uuid(),
            sa.ForeignKey("moderation_account_block.id", ondelete="SET NULL"),
        ),
    )


def downgrade() -> None:
    op.drop_column("identity_session", "revoked_by_block_id")
