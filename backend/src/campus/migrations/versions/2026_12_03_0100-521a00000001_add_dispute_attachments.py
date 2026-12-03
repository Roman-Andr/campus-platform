"""Attach private photos to disputes.

Revision ID: 521a00000001
Revises: 5ab5814f792e
"""

import sqlalchemy as sa
from alembic import op

revision = "521a00000001"
down_revision = "5ab5814f792e"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("file", sa.Column("dispute_id", sa.Uuid(), nullable=True))
    op.create_foreign_key(
        op.f("fk_file_dispute_id_moderation_dispute"),
        "file",
        "moderation_dispute",
        ["dispute_id"],
        ["id"],
        ondelete="RESTRICT",
    )
    op.create_index(op.f("ix_file_dispute_id"), "file", ["dispute_id"])
    op.drop_constraint(op.f("ck_file_single_owner"), "file", type_="check")
    op.create_check_constraint(
        op.f("ck_file_single_owner"),
        "file",
        "num_nonnulls(listing_id, profile_user_id, chat_id, dispute_id) <= 1",
    )
    op.create_check_constraint(
        op.f("ck_file_dispute_attachment"),
        "file",
        "(dispute_id IS NOT NULL) = (purpose = 'dispute_photo')",
    )


def downgrade() -> None:
    op.drop_constraint(op.f("ck_file_dispute_attachment"), "file", type_="check")
    op.execute("UPDATE file SET purpose = 'listing_photo' WHERE dispute_id IS NOT NULL")
    op.drop_constraint(op.f("ck_file_single_owner"), "file", type_="check")
    op.create_check_constraint(
        op.f("ck_file_single_owner"),
        "file",
        "num_nonnulls(listing_id, profile_user_id, chat_id) <= 1",
    )
    op.drop_index(op.f("ix_file_dispute_id"), table_name="file")
    op.drop_constraint(
        op.f("fk_file_dispute_id_moderation_dispute"), "file", type_="foreignkey"
    )
    op.drop_column("file", "dispute_id")
