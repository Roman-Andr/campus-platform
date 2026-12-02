"""Add area affiliations and backfill the profile claims.

Revision ID: 426a00000001
Revises: 94a000000001
"""

import sqlalchemy as sa
from alembic import op

revision = "426a00000001"
down_revision = "d2057f994748"


def upgrade() -> None:
    op.add_column(
        "identity_user",
        sa.Column(
            "area_privacy", sa.String(8), server_default="students", nullable=False
        ),
    )
    op.create_check_constraint(
        op.f("ck_identity_user_area_privacy"),
        "identity_user",
        "area_privacy IN ('students', 'related')",
    )
    op.create_table(
        "identity_affiliation",
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("kind", sa.String(9), nullable=False),
        sa.Column("dormitory_id", sa.Uuid()),
        sa.Column("faculty_id", sa.Uuid()),
        sa.Column("state", sa.String(9), nullable=False),
        sa.Column("channel", sa.String(16)),
        sa.Column("confirmed_by", sa.Uuid()),
        sa.Column("confirmed_at", sa.DateTime(timezone=True)),
        sa.Column("expires_at", sa.DateTime(timezone=True)),
        sa.Column("reminded_for", sa.DateTime(timezone=True)),
        sa.Column("revocation_reason", sa.String(1000)),
        sa.PrimaryKeyConstraint("id"),
        sa.UniqueConstraint("user_id", "kind"),
        sa.ForeignKeyConstraint(["user_id"], ["identity_user.id"], ondelete="CASCADE"),
        sa.ForeignKeyConstraint(
            ["dormitory_id"], ["university_dormitory.id"], ondelete="RESTRICT"
        ),
        sa.ForeignKeyConstraint(
            ["faculty_id"], ["university_faculty.id"], ondelete="RESTRICT"
        ),
        sa.ForeignKeyConstraint(
            ["confirmed_by"], ["identity_user.id"], ondelete="SET NULL"
        ),
        sa.CheckConstraint(
            "(kind = 'dormitory' AND dormitory_id IS NOT NULL AND faculty_id IS NULL)"
            " OR (kind = 'faculty' AND faculty_id IS NOT NULL"
            " AND dormitory_id IS NULL)",
            name="area",
        ),
        sa.CheckConstraint(
            "state IN ('claimed', 'confirmed', 'expired', 'revoked')", name="state"
        ),
        sa.CheckConstraint(
            "channel IN ('list', 'headman', 'administrator')", name="channel"
        ),
        sa.CheckConstraint(
            "(state <> 'confirmed' OR confirmed_at IS NOT NULL)"
            " AND ((confirmed_at IS NULL AND channel IS NULL AND expires_at IS NULL"
            " AND confirmed_by IS NULL) OR"
            " (confirmed_at IS NOT NULL AND channel IS NOT NULL"
            " AND ((kind = 'dormitory') = (expires_at IS NOT NULL))))"
            " AND ((state = 'revoked') = (revocation_reason IS NOT NULL))",
            name="proof",
        ),
    )
    op.execute("""
        INSERT INTO identity_affiliation
            (created_at, updated_at, user_id, kind, dormitory_id, faculty_id, state)
        SELECT now(), now(), id, 'dormitory', dormitory_id, NULL::uuid, 'claimed'
        FROM identity_user WHERE dormitory_id IS NOT NULL
        UNION ALL
        SELECT now(), now(), id, 'faculty', NULL::uuid, faculty_id, 'claimed'
        FROM identity_user WHERE faculty_id IS NOT NULL
    """)


def downgrade() -> None:
    op.execute(
        "DELETE FROM deadline WHERE topic IN "
        "('identity.affiliation.remind', 'identity.affiliation.expire')"
    )
    op.drop_table("identity_affiliation")
    op.drop_column("identity_user", "area_privacy")
