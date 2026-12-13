"""Store one curated reaction per ordinary-chat member and message.

Revision ID: 871a00000001
Revises: 868a00000002
"""

import sqlalchemy as sa
from alembic import op

revision = "871a00000001"
down_revision = "868a00000002"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "chat_message_reaction",
        sa.Column("chat_id", sa.Uuid(), nullable=False),
        sa.Column("message_id", sa.Uuid(), nullable=False),
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("kind", sa.String(8), nullable=False),
        sa.CheckConstraint(
            "kind IN ('like', 'love', 'laugh', 'wow', 'sad')",
            name=op.f("ck_chat_message_reaction_kind"),
        ),
        sa.PrimaryKeyConstraint("chat_id", "message_id", "user_id"),
        sa.ForeignKeyConstraint(["chat_id"], ["chat.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(["user_id"], ["identity_user.id"], ondelete="CASCADE"),
    )
    op.create_index(
        "ix_chat_message_reaction_actor", "chat_message_reaction", ["user_id"]
    )


def downgrade() -> None:
    # A schema rollback needs a deliberate data-retirement decision.
    op.execute(
        """
        DO $$
        BEGIN
            IF EXISTS (SELECT 1 FROM chat_message_reaction) THEN
                RAISE EXCEPTION 'Remove ordinary chat reactions before downgrade';
            END IF;
        END
        $$
        """
    )
    op.drop_table("chat_message_reaction")
