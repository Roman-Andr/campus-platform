"""Add scoped references for ordinary chat shared pins.

Revision ID: 872a00000001
Revises: 871a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "872a00000001"
down_revision = "871a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "chat_message_pin",
        sa.Column("chat_id", sa.Uuid(), nullable=False),
        sa.Column("message_id", sa.Uuid(), nullable=False),
        sa.Column("message_sequence", sa.BigInteger(), nullable=False),
        sa.Column("pinned_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint(
            "message_sequence > 0", name=op.f("ck_chat_message_pin_sequence_positive")
        ),
        sa.ForeignKeyConstraint(
            ["chat_id"],
            ["chat.id"],
            name=op.f("fk_chat_message_pin_chat_id_chat"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint(
            "chat_id", "message_id", name=op.f("pk_chat_message_pin")
        ),
    )


def downgrade() -> None:
    op.drop_table("chat_message_pin")
