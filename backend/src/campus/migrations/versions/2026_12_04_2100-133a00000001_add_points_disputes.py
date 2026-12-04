"""Support capped transfers and points disputes.

Revision ID: 133a00000001
Revises: 135a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "133a00000001"
down_revision = "135a00000001"
branch_labels = None
depends_on = None

_LEDGER = (
    "(kind IN ('start', 'delete') AND interaction_id IS NULL AND reserved_delta = 0)"
    " OR (interaction_id IS NOT NULL AND ("
    "(kind = 'reserve' AND balance_delta = 0 AND reserved_delta > 0)"
    " OR (kind = 'release' AND balance_delta = 0 AND reserved_delta < 0)"
    " OR (kind = 'transfer' AND ("
    "({debit}) OR (balance_delta > 0 AND reserved_delta = 0))){compensation}))"
)
_KINDS = "kind IN ('no_show','not_returned','payment'{points})"
_ACTIONS = (
    "action IS NULL OR action IN ('keep','lift_no_show','complete','confirm_payment',"
    "'reject_payment','late_qr','legacy'{points})"
)


def _replace(table: str, name: str, check: str) -> None:
    op.drop_constraint(op.f(name), table, type_="check")
    op.create_check_constraint(op.f(name), table, check)


def upgrade() -> None:
    _replace(
        "point_operation",
        "ck_point_operation_deltas",
        _LEDGER.format(
            debit="balance_delta >= reserved_delta AND balance_delta < 0",
            compensation=(
                " OR (kind = 'compensation' AND balance_delta <> 0"
                " AND reserved_delta = 0)"
            ),
        ),
    )
    op.create_index(
        "ix_point_operation_monthly_credits",
        "point_operation",
        ["user_id", "created_at"],
        postgresql_where=sa.text("kind = 'transfer' AND balance_delta > 0"),
    )
    op.create_index(
        "uq_point_operation_compensation",
        "point_operation",
        ["interaction_id", "user_id"],
        unique=True,
        postgresql_where=sa.text("kind = 'compensation'"),
    )
    _replace(
        "moderation_dispute",
        "ck_moderation_dispute_kind",
        _KINDS.format(points=",'points'"),
    )
    _replace(
        "moderation_dispute",
        "ck_moderation_dispute_action",
        _ACTIONS.format(points=",'reduce_points','cancel_points'"),
    )
    op.create_check_constraint(
        op.f("ck_moderation_dispute_points_subject"),
        "moderation_dispute",
        "kind <> 'points' OR interaction_id IS NOT NULL",
    )
    op.create_index(
        "uq_moderation_dispute_points_subject",
        "moderation_dispute",
        ["interaction_id"],
        unique=True,
        postgresql_where=sa.text("kind = 'points'"),
    )


def downgrade() -> None:
    # Restoring the old checks refuses to discard financial or dispute history.
    op.drop_index(
        "uq_moderation_dispute_points_subject", table_name="moderation_dispute"
    )
    op.drop_constraint(
        op.f("ck_moderation_dispute_points_subject"),
        "moderation_dispute",
        type_="check",
    )
    _replace(
        "moderation_dispute", "ck_moderation_dispute_kind", _KINDS.format(points="")
    )
    _replace(
        "moderation_dispute", "ck_moderation_dispute_action", _ACTIONS.format(points="")
    )
    op.drop_index("uq_point_operation_compensation", table_name="point_operation")
    op.drop_index("ix_point_operation_monthly_credits", table_name="point_operation")
    _replace(
        "point_operation",
        "ck_point_operation_deltas",
        _LEDGER.format(
            debit="balance_delta = reserved_delta AND reserved_delta < 0",
            compensation="",
        ),
    )
