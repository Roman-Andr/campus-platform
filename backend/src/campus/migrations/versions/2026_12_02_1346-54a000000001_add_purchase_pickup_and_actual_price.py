"""add purchase pickup and actual price window

Revision ID: 54a000000001
Revises: 94a000000001
Create Date: 2026-12-02 13:46:40.972101+00:00
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "54a000000001"
down_revision: str | Sequence[str] | None = "94a000000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "listing", sa.Column("purchase_price_changed_at", sa.DateTime(timezone=True))
    )
    op.add_column(
        "listing", sa.Column("purchase_pickup_at", sa.DateTime(timezone=True))
    )
    op.add_column("listing", sa.Column("purchase_pickup_location", sa.Text()))
    op.create_check_constraint(
        op.f("ck_listing_purchase_pickup_complete"),
        "listing",
        "(purchase_pickup_at IS NULL AND purchase_pickup_location IS NULL) OR "
        "(kind = 'purchase' AND purchase_pickup_at IS NOT NULL "
        "AND purchase_pickup_location IS NOT NULL)",
    )
    # Preserve payment confirmations made before pickup scheduling existed.
    op.execute("""
        UPDATE listing_interaction AS interaction
        SET stage = 'paid'
        FROM listing_payment_claim AS claim
        WHERE claim.interaction_id = interaction.id
          AND claim.status = 'confirmed'
          AND interaction.status IN ('accepted', 'no_show')
    """)


def downgrade() -> None:
    op.execute("""
        UPDATE listing_interaction AS interaction
        SET stage = 'fixed'
        FROM listing
        WHERE listing.id = interaction.listing_id
          AND listing.kind = 'purchase'
          AND interaction.stage = 'paid'
    """)
    op.drop_constraint(
        op.f("ck_listing_purchase_pickup_complete"), "listing", type_="check"
    )
    op.drop_column("listing", "purchase_pickup_location")
    op.drop_column("listing", "purchase_pickup_at")
    op.drop_column("listing", "purchase_price_changed_at")
