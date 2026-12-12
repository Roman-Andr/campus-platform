"""Associate private photos with assistant exchanges.

Revision ID: 772a00000001
Revises: 297b61e02a91
"""

from alembic import op
from sqlalchemy import Column, Uuid, text
from sqlalchemy.dialects.postgresql import ARRAY

revision = "772a00000001"
down_revision = "297b61e02a91"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_index(
        "ix_file_assistant_photo_owner",
        "file",
        ["owner_id", "expires_at"],
        postgresql_where=text("purpose = 'assistant_photo'"),
    )
    op.add_column(
        "ai_assistant_turn",
        Column("photo_ids", ARRAY(Uuid), nullable=False, server_default=text("'{}'")),
    )


def downgrade() -> None:
    op.drop_column("ai_assistant_turn", "photo_ids")
    op.drop_index("ix_file_assistant_photo_owner", table_name="file")
