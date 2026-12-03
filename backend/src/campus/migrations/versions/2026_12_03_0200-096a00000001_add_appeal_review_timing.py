"""Persist the first auto-hide timestamp and the appeal's corrective action.

Revision ID: 096a00000001
Revises: 535a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "096a00000001"
down_revision = "535a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "moderation_complaint_case",
        sa.Column("auto_hidden_at", sa.DateTime(timezone=True), nullable=True),
    )
    op.execute(
        """
        UPDATE moderation_complaint_case AS complaint
        SET auto_hidden_at = first_hide.occurred_at
        FROM (
            SELECT details ->> 'case_id' AS case_id, min(occurred_at) AS occurred_at
            FROM audit_record
            WHERE action = 'moderation.content.autohide'
            GROUP BY details ->> 'case_id'
        ) AS first_hide
        WHERE first_hide.case_id = complaint.id::text
        """
    )
    op.execute(
        "UPDATE moderation_complaint_case SET auto_hidden_at = hidden_at "
        "WHERE auto_hidden_at IS NULL AND hide_source = 'weight'"
    )
    op.add_column(
        "moderation_appeal",
        sa.Column("dispute_action", sa.String(20), nullable=True),
    )


def downgrade() -> None:
    op.drop_column("moderation_appeal", "dispute_action")
    op.drop_column("moderation_complaint_case", "auto_hidden_at")
