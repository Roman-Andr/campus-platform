"""Add who sees the dormitory, faculty and course of a public profile."""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "75a000000001"
down_revision: str | Sequence[str] | None = "91a000000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

TABLE = "identity_user"
CHECK = "ck_identity_user_details_policy"


def upgrade() -> None:
    op.add_column(
        TABLE,
        sa.Column(
            "details_policy",
            sa.String(length=16),
            server_default=sa.text("'students'"),
            nullable=False,
        ),
    )
    op.create_check_constraint(
        op.f(CHECK), TABLE, "details_policy IN ('students', 'related')"
    )


def downgrade() -> None:
    op.drop_constraint(op.f(CHECK), TABLE, type_="check")
    op.drop_column(TABLE, "details_policy")
