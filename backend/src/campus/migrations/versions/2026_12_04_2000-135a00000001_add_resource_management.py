"""Add descriptions and deferred settings to managed booking resources."""

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects.postgresql import JSONB

revision = "135a00000001"
down_revision = "132a00000001"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("booking_resource", sa.Column("description", sa.Text()))
    op.add_column("booking_resource", sa.Column("pending_change", JSONB()))


def downgrade() -> None:
    op.drop_column("booking_resource", "pending_change")
    op.drop_column("booking_resource", "description")
