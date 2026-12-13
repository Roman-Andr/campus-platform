"""Reserve private ordinary chat document uploads.

Revision ID: 868a00000001
Revises: 631a00000001
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "868a00000001"
down_revision: str | Sequence[str] | None = "631a00000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

COLUMNS = (
    ("document_name", sa.String(180)),
    ("document_media_type", sa.String(32)),
    ("document_request_key", sa.Uuid()),
    ("document_digest", sa.String(64)),
)


def upgrade() -> None:
    for name, type_ in COLUMNS:
        op.add_column("file", sa.Column(name, type_, nullable=True))
    op.create_check_constraint(
        op.f("ck_file_chat_document_metadata"),
        "file",
        "(purpose = 'chat_document' AND chat_id IS NOT NULL "
        "AND document_name IS NOT NULL AND document_media_type IS NOT NULL "
        "AND document_media_type IN ('text/plain', 'application/pdf') "
        "AND size > 0 AND size <= 10485760 AND document_request_key IS NOT NULL "
        "AND (status <> 'ready' OR document_digest IS NOT NULL)) OR "
        "(purpose <> 'chat_document' AND num_nonnulls(document_name, "
        "document_media_type, document_request_key, document_digest) = 0)",
    )
    op.create_index(
        "uq_file_chat_document_request",
        "file",
        ["owner_id", "chat_id", "document_request_key"],
        unique=True,
        postgresql_where=sa.text("purpose = 'chat_document'"),
    )


def downgrade() -> None:
    # Refuse to strand private objects. Let ordinary retention purge first.
    result = op.get_bind().execute(
        sa.text("SELECT EXISTS (SELECT 1 FROM file WHERE purpose = 'chat_document')")
    )
    if result.scalar():
        raise RuntimeError("Remove retained chat documents before downgrade")
    op.drop_index("uq_file_chat_document_request", table_name="file")
    op.drop_constraint(op.f("ck_file_chat_document_metadata"), "file", type_="check")
    for name, _ in reversed(COLUMNS):
        op.drop_column("file", name)
