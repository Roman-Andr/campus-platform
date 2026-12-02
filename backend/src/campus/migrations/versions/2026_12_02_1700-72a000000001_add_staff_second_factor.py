"""Add the TOTP second factor of moderators and administrators.

``identity_second_factor`` keeps the sealed TOTP secret of a user, its
confirmation time, the time step of the last accepted code and the shared
counter of wrong codes with its lock. ``identity_recovery_code`` keeps only
HMACs of the one-time recovery codes with their use time. A web panel
session records when it passed the second factor in
``identity_session.second_factor_at``; existing sessions have not.

Revision ID: 72a000000001
Revises: 91a000000001
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "72a000000001"
down_revision: str | Sequence[str] | None = "426a00000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "identity_session",
        sa.Column("second_factor_at", sa.DateTime(timezone=True), nullable=True),
    )
    op.create_table(
        "identity_second_factor",
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("secret_sealed", sa.LargeBinary(), nullable=False),
        sa.Column("confirmed_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("last_used_step", sa.BigInteger(), nullable=True),
        sa.Column(
            "failed_attempts", sa.Integer(), server_default=sa.text("0"), nullable=False
        ),
        sa.Column("locked_until", sa.DateTime(timezone=True), nullable=True),
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint(
            "failed_attempts >= 0",
            name=op.f("ck_identity_second_factor_failed_attempts_not_negative"),
        ),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["identity_user.id"],
            name=op.f("fk_identity_second_factor_user_id_identity_user"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_identity_second_factor")),
        sa.UniqueConstraint("user_id", name=op.f("uq_identity_second_factor_user_id")),
    )
    op.create_table(
        "identity_recovery_code",
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("code_hash", sa.String(length=64), nullable=False),
        sa.Column("used_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["identity_user.id"],
            name=op.f("fk_identity_recovery_code_user_id_identity_user"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_identity_recovery_code")),
        sa.UniqueConstraint(
            "user_id",
            "code_hash",
            name=op.f("uq_identity_recovery_code_user_id_code_hash"),
        ),
    )


def downgrade() -> None:
    op.drop_table("identity_recovery_code")
    op.drop_table("identity_second_factor")
    op.drop_column("identity_session", "second_factor_at")
