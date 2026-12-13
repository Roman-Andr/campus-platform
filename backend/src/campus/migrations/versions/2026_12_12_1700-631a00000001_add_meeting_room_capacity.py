"""Record verified room capacity without classifying existing resources.

Revision ID: 631a00000001
Revises: 793a00000001
Create Date: 2026-12-12 17:00:00
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "631a00000001"
down_revision: str | Sequence[str] | None = "793a00000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "booking_resource", sa.Column("meeting_capacity", sa.Integer(), nullable=True)
    )
    op.create_check_constraint(
        op.f("ck_booking_resource_meeting_capacity"),
        "booking_resource",
        "meeting_capacity > 0",
    )


def downgrade() -> None:
    op.drop_constraint(
        op.f("ck_booking_resource_meeting_capacity"), "booking_resource", type_="check"
    )
    op.drop_column("booking_resource", "meeting_capacity")
