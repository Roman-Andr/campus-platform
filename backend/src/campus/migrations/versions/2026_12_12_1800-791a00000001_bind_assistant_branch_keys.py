"""Bind assistant conversation creation keys to branch requests.

Revision ID: 791a00000001
Revises: 794a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "791a00000001"
down_revision = "794a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "ai_assistant_conversation",
        sa.Column("branch_key_digest", sa.String(length=64), nullable=True),
    )


def downgrade() -> None:
    op.drop_column("ai_assistant_conversation", "branch_key_digest")
