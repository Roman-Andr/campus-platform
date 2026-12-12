"""Save private retained assistant message pointers.

Revision ID: 794a00000001
Revises: 788caa000001
"""

import sqlalchemy as sa
from alembic import op

revision = "794a00000001"
down_revision = "788caa000001"
branch_labels = None
depends_on = None

TABLE = "ai_assistant_bookmark"


def upgrade() -> None:
    op.create_table(
        TABLE,
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("turn_id", sa.Uuid(), nullable=False),
        sa.Column("part", sa.String(6), nullable=False),
        sa.Column("label", sa.String(80), nullable=True),
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint(
            "part IN ('prompt', 'answer')",
            name=op.f("ck_ai_assistant_bookmark_valid_part"),
        ),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["identity_user.id"],
            name=op.f("fk_ai_assistant_bookmark_user_id_identity_user"),
            ondelete="CASCADE",
        ),
        sa.ForeignKeyConstraint(
            ["turn_id"],
            ["ai_assistant_turn.id"],
            name=op.f("fk_ai_assistant_bookmark_turn_id_ai_assistant_turn"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_ai_assistant_bookmark")),
        sa.UniqueConstraint(
            "user_id",
            "turn_id",
            "part",
            name=op.f("uq_ai_assistant_bookmark_user_id_turn_id_part"),
        ),
    )
    op.create_index(
        "ix_ai_assistant_bookmark_user_created_id",
        TABLE,
        ["user_id", "created_at", "id"],
    )
    op.create_index("ix_ai_assistant_bookmark_turn_id", TABLE, ["turn_id"])


def downgrade() -> None:
    op.drop_table(TABLE)
