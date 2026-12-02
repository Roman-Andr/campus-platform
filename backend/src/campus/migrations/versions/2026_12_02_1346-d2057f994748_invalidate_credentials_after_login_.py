"""invalidate credentials after login recovery

Revision ID: d2057f994748
Revises: 94a000000001
Create Date: 2026-12-02 13:46:31.884914+00:00
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "d2057f994748"
down_revision: str | Sequence[str] | None = "54a000000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "reputation_device_key",
        sa.Column(
            "invalidated_by_recovery",
            sa.Boolean(),
            server_default=sa.false(),
            nullable=False,
        ),
    )
    # Outstanding sign-in codes must still work after code lookups are
    # scoped to an existing account. Registration codes stay unscoped.
    op.execute(
        """
        UPDATE identity_sign_in_code AS code
        SET user_id = address.user_id
        FROM identity_user_email AS address
        WHERE code.email = address.email
          AND code.purpose = 'sign_in' AND code.user_id IS NULL
        """
    )


def downgrade() -> None:
    # Keep the current account's code and discard stale codes for the same
    # address before going back to one unscoped code per address.
    op.execute(
        """
        DELETE FROM identity_sign_in_code AS code
        WHERE code.purpose = 'sign_in' AND code.user_id IS NOT NULL
          AND NOT EXISTS (
            SELECT 1 FROM identity_user_email AS address
            WHERE address.email = code.email AND address.user_id = code.user_id
          )
        """
    )
    op.execute(
        """
        DELETE FROM identity_sign_in_code AS unscoped
        USING identity_sign_in_code AS scoped
        WHERE unscoped.email = scoped.email AND unscoped.purpose = 'sign_in'
          AND scoped.purpose = 'sign_in'
          AND unscoped.user_id IS NULL AND scoped.user_id IS NOT NULL
        """
    )
    op.execute(
        "UPDATE identity_sign_in_code SET user_id = NULL WHERE purpose = 'sign_in'"
    )
    op.drop_column("reputation_device_key", "invalidated_by_recovery")
