"""Remember which ordered photo references came from the attachment library.

Revision ID: 793a00000001
Revises: 794a00000001
"""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision = "793a00000001"
down_revision = "794a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "ai_assistant_turn",
        sa.Column(
            "reused_photo_ids",
            postgresql.ARRAY(sa.Uuid()),
            nullable=False,
            server_default="{}",
        ),
    )


def downgrade() -> None:
    op.drop_column("ai_assistant_turn", "reused_photo_ids")
