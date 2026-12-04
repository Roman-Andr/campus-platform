"""Store each user's dismissed skill matches."""

import sqlalchemy as sa
from alembic import op

revision = "129a00000001"
down_revision = "5dc3a2e14262"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "identity_hidden_skill_match",
        sa.Column(
            "user_id",
            sa.Uuid(),
            sa.ForeignKey("identity_user.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column(
            "match_id",
            sa.Uuid(),
            sa.ForeignKey("identity_user.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.CheckConstraint("user_id <> match_id", name="different_users"),
    )
    op.create_index(
        op.f("ix_identity_hidden_skill_match_match_id"),
        "identity_hidden_skill_match",
        ["match_id"],
    )


def downgrade() -> None:
    op.drop_table("identity_hidden_skill_match")
