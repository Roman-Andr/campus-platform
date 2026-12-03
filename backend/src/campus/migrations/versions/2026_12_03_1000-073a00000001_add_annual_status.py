"""Track annual account status confirmation and reminders.

Revision ID: 073a00000001
Revises: 111a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "073a00000001"
down_revision = "111a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "identity_user",
        sa.Column("status_confirmed_at", sa.DateTime(timezone=True), nullable=True),
    )
    op.add_column(
        "identity_user", sa.Column("status_opening_reminder_year", sa.Integer())
    )
    op.add_column(
        "identity_user", sa.Column("status_final_reminder_year", sa.Integer())
    )
    op.execute(
        """
        UPDATE identity_user AS u
        SET status_confirmed_at = evidence.confirmed_at
        FROM (
            SELECT user_id, max(confirmed_at) AS confirmed_at
            FROM (
                SELECT user_id, verified_at AS confirmed_at
                FROM identity_user_email WHERE kind = 'corporate'
                UNION ALL
                SELECT e.user_id, c.consumed_at
                FROM identity_sign_in_code AS c
                JOIN identity_user_email AS e
                  ON e.email = c.email AND e.user_id = c.user_id
                WHERE e.kind = 'corporate' AND c.purpose = 'sign_in'
                  AND c.consumed_at IS NOT NULL
            ) AS proof
            GROUP BY user_id
        ) AS evidence
        WHERE u.id = evidence.user_id
        """
    )


def downgrade() -> None:
    op.drop_column("identity_user", "status_final_reminder_year")
    op.drop_column("identity_user", "status_opening_reminder_year")
    op.drop_column("identity_user", "status_confirmed_at")
