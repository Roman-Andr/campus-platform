"""Persist assistant proposals and mark manually sent assistant drafts."""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects.postgresql import JSONB

revision = "115a00000001"
down_revision = "113a00000001"
branch_labels = None
depends_on = None

_CHAT_COLUMNS = (
    "id, chat_id, sender_id, client_id, sequence, text, reply_to_id, "
    "version, deleted_at, search_vector, created_at"
)


def _chat_history(columns: str) -> None:
    op.execute(
        f"CREATE OR REPLACE VIEW chat_message_history AS "  # noqa: S608 - fixed columns
        f"SELECT {columns} FROM chat_message "
        f"UNION ALL SELECT {columns} FROM chat_message_archive"
    )


def upgrade() -> None:
    op.add_column(
        "ai_assistant_turn",
        sa.Column("action_notices", JSONB(), server_default="[]", nullable=False),
    )
    op.create_table(
        "ai_assistant_action",
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("turn_id", sa.Uuid(), nullable=False),
        sa.Column("operation", sa.String(), nullable=False),
        sa.Column("parameters", JSONB(), nullable=False),
        sa.Column("target_id", sa.Uuid(), nullable=False),
        sa.Column("target_label", sa.String(), nullable=False),
        sa.Column("target_version", sa.Integer()),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("state", sa.String(), nullable=False),
        sa.Column("confirmed_at", sa.DateTime(timezone=True)),
        sa.Column("failure", JSONB()),
        sa.Column("chat_id", sa.Uuid()),
        sa.CheckConstraint(
            "state IN ('proposed', 'confirmed', 'executed', "
            "'failed', 'rejected', 'expired')",
            name="valid_state",
        ),
        sa.ForeignKeyConstraint(
            ["turn_id"], ["ai_assistant_turn.id"], ondelete="CASCADE"
        ),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index(
        "ix_ai_assistant_action_turn_id", "ai_assistant_action", ["turn_id"]
    )
    for table in ("chat_message", "chat_message_archive"):
        op.add_column(
            table,
            sa.Column(
                "via_assistant", sa.Boolean(), server_default=sa.false(), nullable=False
            ),
        )
    _chat_history(_CHAT_COLUMNS + ", via_assistant")


def downgrade() -> None:
    op.execute("DROP VIEW chat_message_history")
    _chat_history(_CHAT_COLUMNS)
    for table in ("chat_message_archive", "chat_message"):
        op.drop_column(table, "via_assistant")
    op.drop_table("ai_assistant_action")
    op.drop_column("ai_assistant_turn", "action_notices")
