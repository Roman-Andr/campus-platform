"""Retain registration guards and restore sanctions after account deletion.

Revision ID: 213a00000001
Revises: 93a000000001
"""

from typing import Any

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision = "213a00000001"
down_revision = "93a000000001"
branch_labels = None
depends_on = None

BLOCK = "moderation_account_block"
GUARD = "identity_registration_guard"
ADDRESS = "identity_registration_guard_address"
INHERITED = "identity_inherited_no_show"


def _entity_columns() -> tuple[sa.Column[Any], ...]:
    return (
        sa.Column(
            "id", sa.Uuid(), server_default=sa.text("uuidv7()"), primary_key=True
        ),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
    )


def upgrade() -> None:
    op.add_column(BLOCK, sa.Column("source_block_id", sa.Uuid()))
    op.create_foreign_key(
        op.f("fk_moderation_account_block_source_block_id_moderation_account_block"),
        BLOCK,
        BLOCK,
        ["source_block_id"],
        ["id"],
    )
    op.create_index(
        op.f("ix_moderation_account_block_source_block_id"), BLOCK, ["source_block_id"]
    )
    op.create_table(
        GUARD,
        *_entity_columns(),
        sa.Column("user_id", sa.Uuid(), sa.ForeignKey("identity_user.id"), unique=True),
        sa.Column("block_id", sa.Uuid(), sa.ForeignKey(f"{BLOCK}.id")),
        sa.Column("no_shows", postgresql.JSONB(), nullable=False),
    )
    op.create_table(
        ADDRESS,
        sa.Column("address_hash", sa.String(64), primary_key=True),
        sa.Column(
            "guard_id",
            sa.Uuid(),
            sa.ForeignKey(f"{GUARD}.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index(
        op.f("ix_identity_registration_guard_address_guard_id"), ADDRESS, ["guard_id"]
    )
    op.create_index(
        op.f("ix_identity_registration_guard_address_expires_at"),
        ADDRESS,
        ["expires_at"],
    )
    op.create_table(
        INHERITED,
        *_entity_columns(),
        sa.Column(
            "user_id", sa.Uuid(), sa.ForeignKey("identity_user.id"), nullable=False
        ),
        sa.Column("marked_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("interaction_kind", sa.String(32), nullable=False),
    )
    op.create_index(
        op.f("ix_identity_inherited_no_show_user_id"), INHERITED, ["user_id"]
    )


def downgrade() -> None:
    op.drop_table(INHERITED)
    op.drop_table(ADDRESS)
    op.drop_table(GUARD)
    op.drop_index(op.f("ix_moderation_account_block_source_block_id"), table_name=BLOCK)
    op.drop_constraint(
        op.f("fk_moderation_account_block_source_block_id_moderation_account_block"),
        BLOCK,
        type_="foreignkey",
    )
    op.drop_column(BLOCK, "source_block_id")
