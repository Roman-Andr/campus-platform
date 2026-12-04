"""Track local embeddings separately from billed provider usage."""

import sqlalchemy as sa
from alembic import op

revision = "630a00000001"
down_revision = "629a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "ai_request_charge",
        sa.Column("local", sa.Boolean(), nullable=False, server_default=sa.false()),
    )


def downgrade() -> None:
    op.drop_column("ai_request_charge", "local")
