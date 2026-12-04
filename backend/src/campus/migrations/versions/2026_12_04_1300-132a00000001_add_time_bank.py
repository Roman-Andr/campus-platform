"""Add time-bank accounts, ledger and paid service duration.

Revision ID: 132a00000001
Revises: 131a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "132a00000001"
down_revision = "131a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("listing", sa.Column("points_duration_minutes", sa.Integer()))
    op.create_check_constraint(
        op.f("ck_listing_points_duration"),
        "listing",
        "points_duration_minutes IS NULL OR (kind IN ('help', 'skill') "
        "AND points_duration_minutes > 0 AND points_duration_minutes % 30 = 0)",
    )
    op.create_table(
        "point_account",
        sa.Column(
            "user_id", sa.Uuid(), sa.ForeignKey("identity_user.id"), primary_key=True
        ),
        sa.Column("balance_units", sa.BigInteger(), nullable=False),
        sa.Column("reserved_units", sa.BigInteger(), nullable=False),
        sa.Column("version", sa.Integer(), nullable=False),
        sa.CheckConstraint("reserved_units >= 0", name="reserved"),
        sa.CheckConstraint("balance_units - reserved_units >= -6", name="available"),
    )
    op.create_table(
        "point_operation",
        sa.Column("id", sa.Uuid(), primary_key=True, server_default=sa.func.uuidv7()),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column(
            "user_id", sa.Uuid(), sa.ForeignKey("point_account.user_id"), nullable=False
        ),
        sa.Column("interaction_id", sa.Uuid(), sa.ForeignKey("listing_interaction.id")),
        sa.Column("kind", sa.String(16), nullable=False),
        sa.Column("balance_delta", sa.BigInteger(), nullable=False),
        sa.Column("reserved_delta", sa.BigInteger(), nullable=False),
        sa.CheckConstraint(
            "(kind IN ('start', 'delete') AND interaction_id IS NULL "
            "AND reserved_delta = 0)"
            " OR (interaction_id IS NOT NULL AND ("
            "(kind = 'reserve' AND balance_delta = 0 AND reserved_delta > 0)"
            " OR (kind = 'release' AND balance_delta = 0 AND reserved_delta < 0)"
            " OR (kind = 'transfer' AND ("
            "(balance_delta = reserved_delta AND reserved_delta < 0)"
            " OR (balance_delta > 0 AND reserved_delta = 0)))))",
            name="deltas",
        ),
    )
    op.create_index(
        "ix_point_operation_user_id_id", "point_operation", ["user_id", "id"]
    )
    op.create_index(
        "uq_point_operation_account_lifecycle",
        "point_operation",
        ["user_id", "kind"],
        unique=True,
        postgresql_where=sa.text("interaction_id IS NULL"),
    )
    op.create_index(
        "uq_point_operation_reserve",
        "point_operation",
        ["interaction_id"],
        unique=True,
        postgresql_where=sa.text("kind = 'reserve'"),
    )
    op.create_index(
        "uq_point_operation_settlement",
        "point_operation",
        ["interaction_id", "user_id"],
        unique=True,
        postgresql_where=sa.text("kind IN ('release', 'transfer')"),
    )
    op.execute(
        "INSERT INTO point_account (user_id, balance_units, reserved_units, version) "
        "SELECT id, 6, 0, 1 FROM identity_user WHERE anonymized_at IS NULL"
    )
    op.execute(
        "INSERT INTO point_operation "
        "(created_at, updated_at, user_id, kind, balance_delta, reserved_delta) "
        "SELECT now(), now(), user_id, 'start', balance_units, 0 FROM point_account"
    )


def downgrade() -> None:
    op.drop_table("point_operation")
    op.drop_table("point_account")
    op.drop_constraint(op.f("ck_listing_points_duration"), "listing", type_="check")
    op.drop_column("listing", "points_duration_minutes")
