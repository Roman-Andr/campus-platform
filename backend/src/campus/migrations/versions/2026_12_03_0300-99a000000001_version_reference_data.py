"""Version administrative reference records and support domain retirement.

Revision ID: 99a000000001
Revises: 535a00000001
"""

import sqlalchemy as sa
from alembic import op

revision = "99a000000001"
down_revision = "535a00000001"
branch_labels = None
depends_on = None

TABLES = (
    "university_city",
    "university_dormitory",
    "university_faculty",
    "university_email_domain",
    "listing_category",
    "identity_skill_tag",
)


def upgrade() -> None:
    for table in TABLES:
        op.add_column(
            table,
            sa.Column("version", sa.Integer(), server_default="1", nullable=False),
        )
    op.add_column(
        "university_email_domain",
        sa.Column("active", sa.Boolean(), server_default=sa.true(), nullable=False),
    )


def downgrade() -> None:
    op.drop_column("university_email_domain", "active")
    for table in reversed(TABLES):
        op.drop_column(table, "version")
