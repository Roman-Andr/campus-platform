"""Store isolated PCM voice attachment metadata and preserve the archive flag.

Revision ID: 867a00000001
Revises: 870a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "867a00000001"
down_revision = "870a00000001"
branch_labels = None
depends_on = None

_TABLES = ("chat_message", "chat_message_archive")
_PREVIOUS_COLUMNS = (
    "id, chat_id, sender_id, client_id, sequence, text, reply_to_id, "
    "version, deleted_at, search_vector, created_at, via_assistant, "
    "has_documents, forwarded"
)
_VOICE_MESSAGE = (
    "NOT has_voice OR (NOT has_documents AND NOT forwarded "
    "AND NOT via_assistant AND reply_to_id IS NULL "
    "AND (text = '' OR (deleted_at IS NOT NULL AND text = ' ')))"
)
_VOICE_FILE = (
    "(purpose = 'chat_voice' AND chat_id IS NOT NULL "
    "AND key = ('chat-voice/' || id::text || '/raw.pcm') "
    "AND size BETWEEN 2 AND 1920000 AND size % 2 = 0 "
    "AND voice_request_key IS NOT NULL "
    "AND (voice_digest IS NULL OR voice_digest ~ '^[0-9a-f]{64}$') "
    "AND (status <> 'ready' OR voice_digest IS NOT NULL) "
    "AND (message_id IS NULL OR (message_position = 0 "
    "AND status IN ('ready', 'rejected') AND voice_digest IS NOT NULL))) "
    "OR (purpose <> 'chat_voice' "
    "AND key NOT LIKE 'chat-voice/%' "
    "AND num_nonnulls(voice_request_key, voice_digest) = 0)"
)


def _history(columns: str) -> None:
    op.execute(
        f"CREATE OR REPLACE VIEW chat_message_history AS "  # noqa: S608 - fixed columns
        f"SELECT {columns} FROM chat_message "
        f"UNION ALL SELECT {columns} FROM chat_message_archive"
    )


def _text_check(table: str, expression: str) -> None:
    name = op.f(f"ck_{table}_text_not_empty")
    op.drop_constraint(name, table, type_="check")
    op.create_check_constraint(name, table, expression)


def upgrade() -> None:
    op.add_column("file", sa.Column("voice_request_key", sa.Uuid(), nullable=True))
    op.add_column("file", sa.Column("voice_digest", sa.String(64), nullable=True))
    op.create_check_constraint(op.f("ck_file_chat_voice_metadata"), "file", _VOICE_FILE)
    op.create_index(
        "uq_file_chat_voice_request",
        "file",
        ["owner_id", "chat_id", "voice_request_key"],
        unique=True,
        postgresql_where=sa.text("purpose = 'chat_voice'"),
    )
    op.create_index(
        "uq_file_chat_voice_message",
        "file",
        ["chat_id", "message_id"],
        unique=True,
        postgresql_where=sa.text("purpose = 'chat_voice' AND message_id IS NOT NULL"),
    )
    for name, column in (
        ("ix_file_voice_chat_lease", "chat_id"),
        ("ix_file_voice_owner_lease", "owner_id"),
    ):
        op.create_index(
            name,
            "file",
            [column, "upload_expires_at"],
            postgresql_where=sa.text("purpose = 'chat_voice' AND message_id IS NULL"),
        )
    for table in _TABLES:
        op.add_column(
            table,
            sa.Column(
                "has_voice", sa.Boolean(), nullable=False, server_default=sa.false()
            ),
        )
        _text_check(table, "length(text) > 0 OR has_documents OR has_voice")
        op.create_check_constraint(
            op.f(f"ck_{table}_voice_only"), table, _VOICE_MESSAGE
        )
    _history(_PREVIOUS_COLUMNS + ", has_voice")


def downgrade() -> None:
    # Refuse instead of dropping retained audio or orphaning private objects.
    # The lock covers the check and the DDL in the same PostgreSQL transaction.
    op.execute(
        "LOCK TABLE chat_message, chat_message_archive, file IN ACCESS EXCLUSIVE MODE"
    )
    voice_exists = op.get_bind().scalar(
        sa.text(
            "SELECT EXISTS (SELECT 1 FROM chat_message_history WHERE has_voice) "
            "OR EXISTS (SELECT 1 FROM file WHERE purpose = 'chat_voice')"
        )
    )
    if voice_exists:
        raise RuntimeError("Retained voice messages or files prevent downgrade")

    op.execute("DROP VIEW chat_message_history")
    for table in _TABLES:
        op.drop_constraint(op.f(f"ck_{table}_voice_only"), table, type_="check")
        _text_check(table, "length(text) > 0 OR has_documents")
        op.drop_column(table, "has_voice")
    _history(_PREVIOUS_COLUMNS)

    op.drop_index("ix_file_voice_owner_lease", table_name="file")
    op.drop_index("ix_file_voice_chat_lease", table_name="file")
    op.drop_index("uq_file_chat_voice_message", table_name="file")
    op.drop_index("uq_file_chat_voice_request", table_name="file")
    op.drop_constraint(op.f("ck_file_chat_voice_metadata"), "file", type_="check")
    op.drop_column("file", "voice_digest")
    op.drop_column("file", "voice_request_key")
