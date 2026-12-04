"""Track club activity and index catalog search."""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects.postgresql import TSVECTOR

revision: str = "142a00000001"
down_revision: str | Sequence[str] | None = "154a00000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.execute("CREATE EXTENSION IF NOT EXISTS pg_trgm")
    op.add_column(
        "community_page",
        sa.Column("inactive", sa.Boolean(), nullable=False, server_default=sa.false()),
    )
    op.add_column(
        "community_page",
        sa.Column("last_published_at", sa.DateTime(timezone=True)),
    )
    op.execute("""
        UPDATE community_page AS page
        SET last_published_at = activity.last_published_at
        FROM (
            SELECT page_id, max(created_at) AS last_published_at
            FROM publication
            WHERE page_id IS NOT NULL
            GROUP BY page_id
        ) AS activity
        WHERE page.id = activity.page_id AND page.kind = 'club'
    """)
    op.add_column(
        "community_page",
        sa.Column(
            "search_vector",
            TSVECTOR(),
            sa.Computed(
                "to_tsvector('russian', name || ' ' || description) || "
                "to_tsvector('english', name || ' ' || description)",
                persisted=True,
            ),
            nullable=False,
        ),
    )
    op.create_index(
        "ix_community_page_catalog_fts",
        "community_page",
        ["search_vector"],
        postgresql_using="gin",
    )
    op.execute("""
        CREATE INDEX ix_community_page_catalog_name_trgm ON community_page
        USING gin (lower(name) gin_trgm_ops)
    """)
    op.execute("""
        CREATE INDEX ix_community_page_catalog_desc_trgm ON community_page
        USING gin (lower(description) gin_trgm_ops)
    """)


def downgrade() -> None:
    op.drop_index("ix_community_page_catalog_desc_trgm", table_name="community_page")
    op.drop_index("ix_community_page_catalog_name_trgm", table_name="community_page")
    op.drop_index("ix_community_page_catalog_fts", table_name="community_page")
    op.drop_column("community_page", "search_vector")
    op.drop_column("community_page", "last_published_at")
    op.drop_column("community_page", "inactive")
