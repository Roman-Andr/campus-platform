"""Persist a destination-only marker for plain-text chat forwarding.

Revision ID: 870a00000001
Revises: 872a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "870a00000001"
down_revision = "872a00000001"
branch_labels = None
depends_on = None

_TABLES = ("chat_message", "chat_message_archive")
_COLUMNS = (
    "id, chat_id, sender_id, client_id, sequence, text, reply_to_id, "
    "version, deleted_at, search_vector, created_at, via_assistant, has_documents"
)


def _history(columns: str) -> None:
    op.execute(
        f"CREATE OR REPLACE VIEW chat_message_history AS "  # noqa: S608 - fixed columns
        f"SELECT {columns} FROM chat_message "
        f"UNION ALL SELECT {columns} FROM chat_message_archive"
    )


def upgrade() -> None:
    for table in _TABLES:
        op.add_column(
            table,
            sa.Column(
                "forwarded", sa.Boolean(), nullable=False, server_default=sa.false()
            ),
        )
    _history(_COLUMNS + ", forwarded")


def downgrade() -> None:
    op.execute("DROP VIEW chat_message_history")
    for table in _TABLES:
        op.drop_column(table, "forwarded")
    _history(_COLUMNS)
