"""Add skill tags and format preference, and an optional help location."""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision = "459a00000001"
down_revision = "213a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "listing_skill",
        sa.Column(
            "tags",
            postgresql.JSONB(),
            nullable=False,
            server_default=sa.text("'[]'::jsonb"),
        ),
    )
    op.add_column(
        "listing_skill",
        sa.Column(
            "preferred_format", sa.String(16), nullable=False, server_default="any"
        ),
    )
    op.create_check_constraint(
        op.f("ck_listing_skill_preferred_format"),
        "listing_skill",
        "preferred_format IN ('in_person','online','any')",
    )
    op.add_column(
        "listing_skill",
        sa.Column(
            "tags_search_vector",
            postgresql.TSVECTOR(),
            sa.Computed(
                "setweight(to_tsvector('russian'::regconfig, tags), 'B') || "
                "setweight(to_tsvector('english'::regconfig, tags), 'B')",
                persisted=True,
            ),
            nullable=False,
        ),
    )
    op.add_column("listing", sa.Column("help_location", sa.Text(), nullable=True))


def downgrade() -> None:
    op.drop_column("listing", "help_location")
    op.drop_column("listing_skill", "tags_search_vector")
    op.drop_constraint(
        op.f("ck_listing_skill_preferred_format"), "listing_skill", type_="check"
    )
    op.drop_column("listing_skill", "preferred_format")
    op.drop_column("listing_skill", "tags")
