"""Store private assistant conversations.

Revision ID: 113a00000001
Revises: 073a00000001
"""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects.postgresql import ARRAY

revision = "113a00000001"
down_revision = "073a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "ai_assistant_turn",
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("request_key", sa.Uuid()),
        sa.Column("prompt", sa.Text(), nullable=False),
        sa.Column("answer", sa.Text()),
        sa.Column("tokens", sa.BigInteger()),
        sa.Column("listing_ids", ARRAY(sa.Uuid()), server_default="{}", nullable=False),
        sa.Column("read_calls", ARRAY(sa.Text()), server_default="{}", nullable=False),
        sa.PrimaryKeyConstraint("id"),
        sa.ForeignKeyConstraint(["user_id"], ["identity_user.id"], ondelete="CASCADE"),
        sa.UniqueConstraint("user_id", "request_key"),
    )
    op.create_index(
        "ix_ai_assistant_turn_created_at", "ai_assistant_turn", ["created_at"]
    )
    op.create_index(
        "ix_ai_assistant_turn_user_id_created_at_id",
        "ai_assistant_turn",
        ["user_id", "created_at", "id"],
    )


def downgrade() -> None:
    op.drop_table("ai_assistant_turn")
