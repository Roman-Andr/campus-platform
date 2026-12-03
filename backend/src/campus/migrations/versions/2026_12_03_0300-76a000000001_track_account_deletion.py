"""Track scheduled account deletion and last sign-in.

Revision ID: 76a000000001
Revises: 92a000000001
"""

import sqlalchemy as sa
from alembic import op

revision = "76a000000001"
down_revision = "92a000000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    for column in (
        "deletion_due_at",
        "deletion_retry_at",
        "anonymized_at",
        "last_sign_in_at",
    ):
        op.add_column("identity_user", sa.Column(column, sa.DateTime(timezone=True)))
    op.create_index(
        op.f("ix_identity_user_deletion_due_at"), "identity_user", ["deletion_due_at"]
    )
    op.execute(
        """
        UPDATE identity_user AS account
        SET last_sign_in_at = history.last_sign_in_at
        FROM (
            SELECT user_id, max(created_at) AS last_sign_in_at
            FROM identity_session GROUP BY user_id
        ) AS history
        WHERE account.id = history.user_id
        """
    )


def downgrade() -> None:
    op.drop_index(op.f("ix_identity_user_deletion_due_at"), table_name="identity_user")
    for column in (
        "last_sign_in_at",
        "anonymized_at",
        "deletion_retry_at",
        "deletion_due_at",
    ):
        op.drop_column("identity_user", column)
