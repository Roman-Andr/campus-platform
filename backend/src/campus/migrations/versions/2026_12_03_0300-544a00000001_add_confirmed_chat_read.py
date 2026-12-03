"""Store explicit personal read receipts separately from unread cursors.

Revision ID: 544a00000001
Revises: 535a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "544a00000001"
down_revision = "535a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "chat_read_state",
        sa.Column("confirmed_read_sequence", sa.BigInteger(), nullable=True),
    )
    op.create_check_constraint(
        op.f("ck_chat_read_state_confirmed_read_sequence_non_negative"),
        "chat_read_state",
        "confirmed_read_sequence >= 0",
    )


def downgrade() -> None:
    op.drop_constraint(
        op.f("ck_chat_read_state_confirmed_read_sequence_non_negative"),
        "chat_read_state",
        type_="check",
    )
    op.drop_column("chat_read_state", "confirmed_read_sequence")
