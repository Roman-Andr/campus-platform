"""Add polls and ballots to page publications."""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision = "143a00000001"
down_revision = "150a00000001"
branch_labels = None
depends_on = None

PLACEMENT = (
    "(kind = 'notice' AND listing_id = id AND listing_id IS NOT NULL "
    "AND page_id IS NULL AND author_id IS NULL AND body IS NULL "
    "AND forum_section_id IS NULL AND title IS NULL) OR "
    "(kind {page_kinds} AND listing_id IS NULL AND page_id IS NOT NULL "
    "AND author_id IS NOT NULL AND body IS NOT NULL "
    "AND forum_section_id IS NULL AND title IS NULL) OR "
    "(kind = 'topic' AND listing_id IS NULL AND page_id IS NULL "
    "AND author_id IS NOT NULL AND body IS NOT NULL "
    "AND forum_section_id IS NOT NULL AND title IS NOT NULL)"
)


def _placement(page_kinds: str) -> None:
    name = op.f("ck_publication_placement")
    op.drop_constraint(name, "publication", type_="check")
    op.create_check_constraint(
        name, "publication", PLACEMENT.format(page_kinds=page_kinds)
    )


def upgrade() -> None:
    _placement("IN ('post', 'poll')")
    op.add_column("publication_version", sa.Column("poll", postgresql.JSONB()))
    op.create_table(
        "publication_poll",
        sa.Column(
            "publication_id",
            sa.Uuid(),
            sa.ForeignKey("publication.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column("options", postgresql.JSONB(), nullable=False),
        sa.Column("anonymous", sa.Boolean(), nullable=False),
        sa.Column("multiple", sa.Boolean(), nullable=False),
        sa.Column("allow_changes", sa.Boolean(), nullable=False),
        sa.Column("ends_at", sa.DateTime(timezone=True)),
    )
    op.create_table(
        "publication_poll_vote",
        sa.Column("id", sa.Uuid(), primary_key=True, server_default=sa.func.uuidv7()),
        sa.Column(
            "poll_id",
            sa.Uuid(),
            sa.ForeignKey("publication_poll.publication_id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column(
            "user_id",
            sa.Uuid(),
            sa.ForeignKey("identity_user.id", ondelete="SET NULL"),
        ),
        sa.Column("option_ids", postgresql.ARRAY(sa.Uuid()), nullable=False),
        sa.CheckConstraint("cardinality(option_ids) > 0", name="nonempty"),
    )
    op.create_index(
        "uq_publication_poll_vote_account",
        "publication_poll_vote",
        ["poll_id", "user_id"],
        unique=True,
        postgresql_where=sa.text("user_id IS NOT NULL"),
    )
    for column in ("poll_id", "user_id"):
        op.create_index(
            f"ix_publication_poll_vote_{column}", "publication_poll_vote", [column]
        )


def downgrade() -> None:
    op.drop_table("publication_poll_vote")
    op.drop_table("publication_poll")
    op.drop_column("publication_version", "poll")
    op.execute("UPDATE publication SET kind = 'post' WHERE kind = 'poll'")
    _placement("= 'post'")
