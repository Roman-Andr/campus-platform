"""Add the food-sharing category.

Revision ID: 137a00000001
Revises: 136a00000001
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "137a00000001"
down_revision: str | Sequence[str] | None = "136a00000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

FOOD_CATEGORY_ID = "b2161bc5-e184-4d5f-8f90-6f49f21d2ef5"
FOOD_CATEGORY_CHECK = f"category_id <> '{FOOD_CATEGORY_ID}' OR kind = 'giveaway'"


def upgrade() -> None:
    op.execute(
        sa.text(
            "INSERT INTO listing_category "
            "(id, code, name_ru, name_en, created_at, updated_at) "
            "VALUES (:id, 'food', :ru, 'Food', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)"
        ).bindparams(id=FOOD_CATEGORY_ID, ru="Еда")
    )
    op.create_check_constraint(
        op.f("ck_listing_food_category_kind"), "listing", FOOD_CATEGORY_CHECK
    )


def downgrade() -> None:
    op.drop_constraint(op.f("ck_listing_food_category_kind"), "listing", type_="check")
    op.execute(
        sa.text(
            "UPDATE listing SET category_id = "
            "(SELECT id FROM listing_category WHERE code = 'other') "
            "WHERE category_id = :id"
        ).bindparams(id=FOOD_CATEGORY_ID)
    )
    op.execute(
        sa.text("DELETE FROM listing_category WHERE id = :id").bindparams(
            id=FOOD_CATEGORY_ID
        )
    )
