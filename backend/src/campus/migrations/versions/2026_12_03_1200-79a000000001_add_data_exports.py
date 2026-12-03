"""Add durable data export requests.

Revision ID: 79a000000001
Revises: 544a00000001
"""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision = "79a000000001"
down_revision = "544a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "data_export",
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("topic", sa.String(length=100), nullable=False),
        sa.Column("payload", postgresql.JSONB(), nullable=False),
        sa.Column("available_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("attempts", sa.Integer(), nullable=False),
        sa.Column("last_error", sa.Text(), nullable=True),
        sa.Column("processed_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("failed_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("owner_id", sa.Uuid(), nullable=False),
        sa.Column("file_id", sa.Uuid(), nullable=True),
        sa.Column("locale", sa.String(length=2), nullable=False),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=True),
        sa.ForeignKeyConstraint(
            ["owner_id"],
            ["identity_user.id"],
            name=op.f("fk_data_export_owner_id_identity_user"),
        ),
        sa.ForeignKeyConstraint(
            ["file_id"], ["file.id"], name=op.f("fk_data_export_file_id_file")
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_data_export")),
        sa.UniqueConstraint("file_id", name=op.f("uq_data_export_file_id")),
    )
    pending = sa.text("processed_at IS NULL AND failed_at IS NULL")
    op.create_index(
        "uq_data_export_owner_pending",
        "data_export",
        ["owner_id"],
        unique=True,
        postgresql_where=pending,
    )
    op.create_index(
        "ix_data_export_due", "data_export", ["available_at"], postgresql_where=pending
    )
    op.create_index(
        "ix_data_export_owner_created", "data_export", ["owner_id", "created_at", "id"]
    )
    op.create_index(
        "ix_data_export_expiry",
        "data_export",
        ["expires_at"],
        postgresql_where=sa.text("file_id IS NOT NULL"),
    )


def downgrade() -> None:
    op.drop_table("data_export")
