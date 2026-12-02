"""Add official affiliation lists and allow partial area prefill.

Revision ID: 429a00000001
Revises: 428a00000001
"""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision = "429a00000001"
down_revision = "428a00000001"
branch_labels = None
depends_on = None

UPLOAD = "identity_official_list_upload"
ENTRY = "identity_official_list_entry"
USER = "identity_user"


def upgrade() -> None:
    op.drop_constraint(op.f("ck_identity_user_profile_whole"), USER, type_="check")
    op.create_check_constraint(
        "profile_areas",
        USER,
        "((city_id IS NOT NULL) ="
        " (faculty_id IS NOT NULL OR dormitory_id IS NOT NULL))"
        " AND (course IS NULL OR faculty_id IS NOT NULL)",
    )
    op.create_table(
        UPLOAD,
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("owner_id", sa.Uuid()),
        sa.Column("kind", sa.String(9), nullable=False),
        sa.Column("dormitory_id", sa.Uuid()),
        sa.Column("faculty_id", sa.Uuid()),
        sa.Column("status", sa.String(12), nullable=False),
        sa.Column("upload_expires_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("submitted_id", sa.Uuid()),
        sa.Column("etag", sa.String(128)),
        sa.Column("failure", sa.String(24)),
        sa.Column("matched", sa.Integer(), nullable=False),
        sa.Column("confirmed", sa.Integer(), nullable=False),
        sa.Column("not_found", sa.Integer(), nullable=False),
        sa.Column("error_count", sa.Integer(), nullable=False),
        sa.Column("errors", postgresql.JSONB(), nullable=False),
        sa.PrimaryKeyConstraint("id"),
        sa.ForeignKeyConstraint(["owner_id"], [f"{USER}.id"], ondelete="SET NULL"),
        sa.ForeignKeyConstraint(
            ["dormitory_id"], ["university_dormitory.id"], ondelete="RESTRICT"
        ),
        sa.ForeignKeyConstraint(
            ["faculty_id"], ["university_faculty.id"], ondelete="RESTRICT"
        ),
        sa.CheckConstraint(
            "(kind = 'dormitory' AND dormitory_id IS NOT NULL AND faculty_id IS NULL)"
            " OR (kind = 'faculty' AND faculty_id IS NOT NULL"
            " AND dormitory_id IS NULL)",
            name="area",
        ),
        sa.CheckConstraint(
            "status IN ('pending', 'processing', 'completed', 'rejected',"
            " 'superseded', 'expired')",
            name="status",
        ),
    )
    op.create_index(op.f(f"ix_{UPLOAD}_dormitory_id"), UPLOAD, ["dormitory_id"])
    op.create_index(op.f(f"ix_{UPLOAD}_faculty_id"), UPLOAD, ["faculty_id"])
    op.create_table(
        ENTRY,
        sa.Column("kind", sa.String(9), nullable=False),
        sa.Column("address_hash", sa.LargeBinary(32), nullable=False),
        sa.Column("upload_id", sa.Uuid(), nullable=False),
        sa.PrimaryKeyConstraint("kind", "address_hash"),
        sa.ForeignKeyConstraint(["upload_id"], [f"{UPLOAD}.id"], ondelete="CASCADE"),
    )
    op.create_index(op.f(f"ix_{ENTRY}_upload_id"), ENTRY, ["upload_id"])
    op.create_index(op.f(f"ix_{ENTRY}_address_hash"), ENTRY, ["address_hash"])


def downgrade() -> None:
    for table in ("outbox_message", "deadline"):
        op.execute(
            f"DELETE FROM {table} WHERE topic LIKE 'identity.official_list.%'"  # noqa: S608
        )
    op.drop_table(ENTRY)
    op.drop_table(UPLOAD)
    # The old constraint cannot retain a dormitory-only prefill.
    op.execute(
        "DELETE FROM identity_affiliation WHERE user_id IN"
        " (SELECT id FROM identity_user"
        " WHERE faculty_id IS NULL AND city_id IS NOT NULL)"
    )
    op.execute(
        "UPDATE identity_user SET city_id = NULL, dormitory_id = NULL"
        " WHERE faculty_id IS NULL AND city_id IS NOT NULL"
    )
    op.drop_constraint(op.f("ck_identity_user_profile_areas"), USER, type_="check")
    op.create_check_constraint(
        "profile_whole",
        USER,
        "(city_id IS NULL) = (faculty_id IS NULL)"
        " AND (city_id IS NOT NULL OR (dormitory_id IS NULL AND course IS NULL))",
    )
