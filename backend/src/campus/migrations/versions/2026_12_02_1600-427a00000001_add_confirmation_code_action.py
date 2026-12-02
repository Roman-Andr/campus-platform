"""Record the action and keep one confirmation code per presenter."""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "427a00000001"
down_revision: str | Sequence[str] | None = "94a000000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

TABLE = "reputation_confirmation_code"
INTERACTION = "uq_reputation_confirmation_code_interaction_id"
PRESENTER = "uq_reputation_confirmation_code_interaction_presenter"
ACTION = "ck_reputation_confirmation_code_action"


def upgrade() -> None:
    op.add_column(
        TABLE,
        sa.Column("action", sa.String(16), nullable=False, server_default="complete"),
    )
    op.alter_column(TABLE, "action", server_default=None)
    op.create_check_constraint(
        op.f(ACTION), TABLE, "action IN ('complete','loan_handover','loan_return')"
    )
    op.create_unique_constraint(
        op.f(PRESENTER), TABLE, ["interaction_id", "presenter_id"]
    )
    op.drop_constraint(op.f(INTERACTION), TABLE, type_="unique")


def downgrade() -> None:
    # The old schema keeps only one row. Preserve the shared attempt budget.
    # The old application cannot redeem a loan code.
    op.execute("""
        WITH consolidated AS (
            SELECT id,
                   row_number() OVER (
                       PARTITION BY interaction_id ORDER BY issued_at DESC, id DESC
                   ) AS position,
                   sum(attempts) OVER (PARTITION BY interaction_id) AS attempts
            FROM reputation_confirmation_code
        ),
        removed AS (
            DELETE FROM reputation_confirmation_code AS code
            USING consolidated
            WHERE code.id = consolidated.id AND consolidated.position > 1
        )
        UPDATE reputation_confirmation_code AS code
        SET attempts = consolidated.attempts
        FROM consolidated
        WHERE code.id = consolidated.id AND consolidated.position = 1
        """)
    op.create_unique_constraint(op.f(INTERACTION), TABLE, ["interaction_id"])
    op.drop_constraint(op.f(PRESENTER), TABLE, type_="unique")
    op.drop_constraint(op.f(ACTION), TABLE, type_="check")
    op.drop_column(TABLE, "action")
