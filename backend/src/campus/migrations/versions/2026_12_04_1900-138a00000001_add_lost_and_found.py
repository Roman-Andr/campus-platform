"""Add lost-and-found notices and private claim descriptions."""

import sqlalchemy as sa
from alembic import op

revision = "138a00000001"
down_revision = "134a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "listing_lost_and_found",
        sa.Column("listing_id", sa.Uuid(), nullable=False),
        sa.Column("direction", sa.String(8), nullable=False),
        sa.Column("category", sa.String(8), nullable=False),
        sa.Column("document_type", sa.String(16), nullable=True),
        sa.Column("place", sa.Text(), nullable=True),
        sa.Column("occurred_on", sa.Date(), nullable=False),
        sa.CheckConstraint(
            "direction IN ('lost', 'found')",
            name=op.f("ck_listing_lost_and_found_direction"),
        ),
        sa.CheckConstraint(
            "(category = 'item' AND document_type IS NULL) OR "
            "(category = 'document' AND document_type IS NOT NULL AND "
            "document_type IN ('student_id', 'pass', 'passport', 'other'))",
            name=op.f("ck_listing_lost_and_found_category_document_type"),
        ),
        sa.ForeignKeyConstraint(
            ["listing_id"],
            ["listing.id"],
            name=op.f("fk_listing_lost_and_found_listing_id_listing"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("listing_id", name=op.f("pk_listing_lost_and_found")),
    )
    op.add_column("listing_interaction", sa.Column("claim_description", sa.Text()))


def downgrade() -> None:
    # Leave published history and interactions intact for rollback.
    op.drop_column("listing_interaction", "claim_description")
    op.drop_table("listing_lost_and_found")
