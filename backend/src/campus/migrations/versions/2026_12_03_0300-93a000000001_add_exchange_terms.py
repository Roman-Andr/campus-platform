"""Add optional exchange terms to listings.

Revision ID: 93a000000001
Revises: 92a000000001
"""

import sqlalchemy as sa
from alembic import op

revision = "93a000000001"
down_revision = "92a000000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("listing", sa.Column("exchange_terms", sa.Text(), nullable=True))
    op.create_check_constraint(
        op.f("ck_listing_exchange_terms_kind"),
        "listing",
        "kind = 'exchange' OR exchange_terms IS NULL",
    )


def downgrade() -> None:
    op.drop_constraint(op.f("ck_listing_exchange_terms_kind"), "listing", type_="check")
    op.drop_column("listing", "exchange_terms")
