"""Store one reaction choice per account and top-level publication.

Revision ID: 156a00000001
Revises: 867a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "156a00000001"
down_revision = "867a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "publication_reaction",
        sa.Column("publication_id", sa.Uuid(), nullable=False),
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("kind", sa.String(8), nullable=False),
        sa.CheckConstraint(
            "kind IN ('like', 'love', 'laugh', 'wow', 'sad')",
            name=op.f("ck_publication_reaction_kind"),
        ),
        sa.ForeignKeyConstraint(
            ["publication_id"], ["publication.id"], ondelete="CASCADE"
        ),
        sa.ForeignKeyConstraint(["user_id"], ["identity_user.id"], ondelete="CASCADE"),
        sa.PrimaryKeyConstraint("publication_id", "user_id"),
    )
    op.create_index(
        "ix_publication_reaction_user_id", "publication_reaction", ["user_id"]
    )


def downgrade() -> None:
    op.execute("LOCK TABLE publication_reaction IN ACCESS EXCLUSIVE MODE")
    op.execute(
        """
        DO $$
        BEGIN
            IF EXISTS (SELECT 1 FROM publication_reaction) THEN
                RAISE EXCEPTION 'Remove publication reactions before downgrade';
            END IF;
        END
        $$
        """
    )
    op.drop_table("publication_reaction")
