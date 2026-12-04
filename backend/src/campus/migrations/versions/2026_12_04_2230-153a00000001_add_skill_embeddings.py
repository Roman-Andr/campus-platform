"""Store one current embedding per skill catalogue tag."""

import sqlalchemy as sa
from alembic import op
from pgvector.sqlalchemy import HALFVEC

revision = "153a00000001"
down_revision = "142a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "profile_skill_embedding",
        sa.Column(
            "tag_id",
            sa.Uuid(),
            sa.ForeignKey("identity_skill_tag.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column("model", sa.String(), nullable=False),
        sa.Column("dimensions", sa.Integer(), nullable=False),
        sa.Column("embedding", HALFVEC(3072), nullable=False),
        sa.Column("text_hash", sa.LargeBinary(), nullable=False),
        sa.Column("indexed_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint("dimensions BETWEEN 1 AND 3072", name="dimensions"),
    )


def downgrade() -> None:
    op.drop_table("profile_skill_embedding")
