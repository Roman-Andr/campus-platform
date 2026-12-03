"""Add the purchase unit label.

Revision ID: 460a00000001
Revises: 213a00000001
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "460a00000001"
down_revision: str | Sequence[str] | None = "213a00000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column("listing", sa.Column("purchase_unit_label", sa.String()))


def downgrade() -> None:
    op.drop_column("listing", "purchase_unit_label")
