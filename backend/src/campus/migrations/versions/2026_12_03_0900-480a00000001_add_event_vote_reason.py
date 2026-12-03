"""Store an optional explanation on each event no-show vote.

Revision ID: 480a00000001
Revises: 544a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "480a00000001"
down_revision = "544a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "reputation_event_no_show_vote",
        sa.Column("reason", sa.Text(), nullable=True),
    )


def downgrade() -> None:
    op.drop_column("reputation_event_no_show_vote", "reason")
