"""Personal page comment policy."""

import sqlalchemy as sa
from alembic import op

revision = "155ca0000001"
down_revision = "772a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "community_page",
        sa.Column(
            "comment_policy", sa.String(16), nullable=False, server_default="everyone"
        ),
    )
    op.create_check_constraint(
        "comment_policy",
        "community_page",
        "comment_policy IN ('everyone', 'subscribers', 'nobody')",
    )


def downgrade() -> None:
    op.drop_constraint("comment_policy", "community_page", type_="check")
    op.drop_column("community_page", "comment_policy")
