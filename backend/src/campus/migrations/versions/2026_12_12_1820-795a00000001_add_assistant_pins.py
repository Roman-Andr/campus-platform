"""Add independent pinned prompt and reply pointers to retained turns.

Revision ID: 795a00000001
Revises: 790a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "795a00000001"
down_revision = "790a00000001"
branch_labels = None
depends_on = None

TURN = "ai_assistant_turn"
INDEX = "ix_ai_assistant_turn_pinned_conversation"


def upgrade() -> None:
    for column in ("prompt_pinned_at", "answer_pinned_at"):
        op.add_column(
            TURN, sa.Column(column, sa.DateTime(timezone=True), nullable=True)
        )
    op.create_index(
        INDEX,
        TURN,
        ["conversation_id"],
        postgresql_where=sa.text(
            "prompt_pinned_at IS NOT NULL OR answer_pinned_at IS NOT NULL"
        ),
    )


def downgrade() -> None:
    op.drop_index(INDEX, table_name=TURN)
    for column in ("answer_pinned_at", "prompt_pinned_at"):
        op.drop_column(TURN, column)
