"""Store group chat summary settings and the latest setting change."""

import sqlalchemy as sa
from alembic import op

revision = "150a00000001"
down_revision = "630a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "chat",
        sa.Column(
            "summary_enabled", sa.Boolean(), server_default="false", nullable=False
        ),
    )
    op.add_column("chat", sa.Column("summary_changed_at", sa.DateTime(timezone=True)))


def downgrade() -> None:
    op.drop_column("chat", "summary_changed_at")
    op.drop_column("chat", "summary_enabled")
