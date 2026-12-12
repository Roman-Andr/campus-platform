"""Bind an assistant turn to the typed context target without a snapshot.

Revision ID: 788caa000001
Revises: 795a00000001
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision: str = "788caa000001"
down_revision: str | Sequence[str] | None = "795a00000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.add_column(
        "ai_assistant_turn",
        sa.Column("context_ref", postgresql.JSONB(none_as_null=True), nullable=True),
    )


def downgrade() -> None:
    op.drop_column("ai_assistant_turn", "context_ref")
