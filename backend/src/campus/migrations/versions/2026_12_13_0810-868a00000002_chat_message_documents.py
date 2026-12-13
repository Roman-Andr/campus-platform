"""Carry attachment-only messages through active storage and archive.

Revision ID: 868a00000002
Revises: 868a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "868a00000002"
down_revision = "868a00000001"
branch_labels = None
depends_on = None

_COLUMNS = (
    "id, chat_id, sender_id, client_id, sequence, text, reply_to_id, "
    "version, deleted_at, search_vector, created_at, via_assistant"
)
_TABLES = ("chat_message", "chat_message_archive")


def _history(columns: str) -> None:
    op.execute(
        f"CREATE OR REPLACE VIEW chat_message_history AS "  # noqa: S608 - fixed columns
        f"SELECT {columns} FROM chat_message "
        f"UNION ALL SELECT {columns} FROM chat_message_archive"
    )


def _change_text_check(table: str, expression: str) -> None:
    name = op.f(f"ck_{table}_text_not_empty")
    op.drop_constraint(name, table, type_="check")
    op.create_check_constraint(name, table, expression)


def upgrade() -> None:
    for table in _TABLES:
        op.add_column(
            table,
            sa.Column(
                "has_documents", sa.Boolean(), nullable=False, server_default=sa.false()
            ),
        )
        _change_text_check(table, "length(text) > 0 OR has_documents")
    _history(_COLUMNS + ", has_documents")


def downgrade() -> None:
    result = op.get_bind().execute(
        sa.text(
            "SELECT EXISTS (SELECT 1 FROM chat_message_history WHERE has_documents)"
        )
    )
    if result.scalar():
        raise RuntimeError("Archive or remove document messages before downgrade")
    op.execute("DROP VIEW chat_message_history")
    for table in _TABLES:
        _change_text_check(table, "length(text) > 0")
        op.drop_column(table, "has_documents")
    _history(_COLUMNS)
