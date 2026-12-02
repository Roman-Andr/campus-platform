"""add listing trust threshold

Revision ID: 5ab5814f792e
Revises: 429a00000001
Create Date: 2026-12-02 21:00:04.708496+00:00
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "5ab5814f792e"
down_revision: str | Sequence[str] | None = "429a00000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "listing",
        sa.Column(
            "trust_min_completed",
            sa.Integer(),
            server_default=sa.text("0"),
            nullable=False,
        ),
    )
    op.add_column(
        "listing",
        sa.Column(
            "trust_no_uncontested_no_shows",
            sa.Boolean(),
            server_default=sa.text("false"),
            nullable=False,
        ),
    )
    op.create_check_constraint(
        op.f("ck_listing_trust_min_completed"), "listing", "trust_min_completed >= 0"
    )


def downgrade() -> None:
    op.drop_constraint(op.f("ck_listing_trust_min_completed"), "listing", type_="check")
    op.drop_column("listing", "trust_no_uncontested_no_shows")
    op.drop_column("listing", "trust_min_completed")
