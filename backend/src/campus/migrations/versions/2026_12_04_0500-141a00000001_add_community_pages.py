"""Add community pages and standalone publications.

Revision ID: 141a00000001
Revises: 129a00000001
"""

from collections.abc import Sequence
from typing import Any
from uuid import UUID

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision: str = "141a00000001"
down_revision: str | Sequence[str] | None = "148a00000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

TARGETS = "'listing','message','review','profile'"
FILE_OWNERS = "listing_id, profile_user_id, chat_id, dispute_id"
CASE_CHECK = "ck_moderation_complaint_case_target_type"


def _entity_columns() -> tuple[sa.Column[Any], ...]:
    return (
        sa.Column(
            "id", sa.Uuid(), server_default=sa.text("uuidv7()"), primary_key=True
        ),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
    )


def _fk(
    column: str, table: str, *, unique: bool | None = None, primary_key: bool = False
) -> sa.Column[UUID]:
    return sa.Column(
        column,
        sa.Uuid(),
        sa.ForeignKey(f"{table}.id"),
        unique=unique,
        primary_key=primary_key,
    )


def _replace_check(table: str, name: str, expression: str) -> None:
    op.drop_constraint(op.f(name), table, type_="check")
    op.create_check_constraint(op.f(name), table, expression)


def _create_pages() -> None:
    op.create_table(
        "community_page",
        *_entity_columns(),
        sa.Column("kind", sa.String(16), nullable=False),
        _fk("dormitory_id", "university_dormitory", unique=True),
        _fk("faculty_id", "university_faculty", unique=True),
        _fk("owner_id", "identity_user"),
        _fk("transfer_to_id", "identity_user"),
        sa.Column("name", sa.String(), nullable=False),
        sa.Column("description", sa.String(), nullable=False),
        sa.Column("frozen", sa.Boolean(), nullable=False),
        sa.Column("deleted_at", sa.DateTime(timezone=True)),
        sa.CheckConstraint(
            "kind IN ('dormitory', 'faculty', 'club', 'personal') "
            "AND (kind = 'dormitory') = (dormitory_id IS NOT NULL) "
            "AND (kind = 'faculty') = (faculty_id IS NOT NULL)",
            name=op.f("ck_community_page_placement"),
        ),
        sa.CheckConstraint(
            "(kind = 'club' AND frozen = (owner_id IS NULL)) OR "
            "(kind != 'club' AND NOT frozen AND "
            "(kind = 'personal') = (owner_id IS NOT NULL))",
            name=op.f("ck_community_page_ownership"),
        ),
    )
    op.create_index("ix_community_page_owner_id", "community_page", ["owner_id"])
    op.create_index(
        "ix_community_page_transfer_to_id", "community_page", ["transfer_to_id"]
    )
    op.create_index(
        "uq_community_page_personal_owner",
        "community_page",
        ["owner_id"],
        unique=True,
        postgresql_where=sa.text("kind = 'personal'"),
    )
    op.create_table(
        "community_page_editor",
        sa.Column(
            "page_id",
            sa.Uuid(),
            sa.ForeignKey("community_page.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        _fk("user_id", "identity_user", primary_key=True),
        sa.Column("assigned_at", sa.DateTime(timezone=True), nullable=False),
    )
    op.create_index(
        "ix_community_page_editor_user_id", "community_page_editor", ["user_id"]
    )


def _extend_publications() -> None:
    op.add_column("publication", sa.Column("id", sa.Uuid()))
    for col in ("created_at", "updated_at"):
        op.add_column("publication", sa.Column(col, sa.DateTime(timezone=True)))
    op.execute(
        "UPDATE publication p SET id = p.listing_id, created_at = l.created_at, "
        "updated_at = l.updated_at FROM listing l WHERE l.id = p.listing_id"
    )
    op.drop_constraint("pk_publication", "publication", type_="primary")
    op.alter_column(
        "publication", "id", nullable=False, server_default=sa.text("uuidv7()")
    )
    op.create_primary_key("pk_publication", "publication", ["id"])
    op.create_unique_constraint(
        "uq_publication_listing_id", "publication", ["listing_id"]
    )
    op.alter_column("publication", "listing_id", nullable=True)
    for col in ("created_at", "updated_at"):
        op.alter_column("publication", col, nullable=False)
    for column in (
        sa.Column("kind", sa.String(16), nullable=False, server_default="notice"),
        _fk("page_id", "community_page"),
        _fk("author_id", "identity_user"),
        sa.Column("body", sa.String()),
        sa.Column(
            "photo_ids",
            postgresql.ARRAY(sa.Uuid()),
            nullable=False,
            server_default="{}",
        ),
        sa.Column("status", sa.String(16), nullable=False, server_default="published"),
        sa.Column("hide_source", sa.String(16)),
        sa.Column("moderation_decision_id", sa.Uuid()),
        sa.Column("edited_at", sa.DateTime(timezone=True)),
        sa.Column("pinned_until", sa.DateTime(timezone=True)),
        sa.Column("closed", sa.Boolean(), nullable=False, server_default=sa.false()),
        sa.Column("deleted_at", sa.DateTime(timezone=True)),
    ):
        op.add_column("publication", column)
        if column.server_default is not None:
            op.alter_column("publication", column.name, server_default=None)
    op.create_check_constraint(
        op.f("ck_publication_placement"),
        "publication",
        "(kind = 'notice' AND listing_id = id AND listing_id IS NOT NULL "
        "AND page_id IS NULL AND author_id IS NULL AND body IS NULL) OR "
        "(kind = 'post' AND listing_id IS NULL AND page_id IS NOT NULL "
        "AND author_id IS NOT NULL AND body IS NOT NULL)",
    )
    op.create_check_constraint(
        op.f("ck_publication_lifecycle"),
        "publication",
        "status IN ('published', 'hidden', 'deleted') "
        "AND (status = 'hidden') = (hide_source IS NOT NULL) "
        "AND (status = 'deleted') = (deleted_at IS NOT NULL) "
        "AND (hide_source IS NULL OR hide_source IN "
        "('automatic', 'headman', 'moderator'))",
    )
    op.create_index(
        "ix_publication_page_id_created_at",
        "publication",
        ["page_id", "created_at", "id"],
    )
    op.create_index("ix_publication_deleted_at", "publication", ["deleted_at"])
    op.create_table(
        "publication_version",
        *_entity_columns(),
        sa.Column(
            "publication_id",
            sa.Uuid(),
            sa.ForeignKey("publication.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("body", sa.String(), nullable=False),
        sa.Column("photo_ids", postgresql.ARRAY(sa.Uuid()), nullable=False),
    )
    for col in ("created_at", "publication_id"):
        op.create_index(f"ix_publication_version_{col}", "publication_version", [col])


def upgrade() -> None:
    _create_pages()
    _extend_publications()
    op.add_column("listing", _fk("club_page_id", "community_page"))
    op.create_index("ix_listing_club_page_id", "listing", ["club_page_id"])
    op.add_column("file", _fk("page_id", "community_page"))
    op.create_unique_constraint("uq_file_page_id", "file", ["page_id"])
    op.add_column("file", _fk("publication_id", "publication"))
    op.create_index("ix_file_publication_id", "file", ["publication_id"])
    _replace_check(
        "file",
        "ck_file_single_owner",
        f"num_nonnulls({FILE_OWNERS}, page_id, publication_id) <= 1",
    )
    _replace_check(
        "moderation_complaint_case",
        CASE_CHECK,
        f"target_type IN ({TARGETS},'publication')",
    )


def downgrade() -> None:
    # This branch adds a new target type. Remove dependent reports before cases.
    op.execute(
        "DELETE FROM moderation_complaint WHERE case_id IN "
        "(SELECT id FROM moderation_complaint_case WHERE target_type = 'publication')"
    )
    op.execute(
        "DELETE FROM moderation_complaint_case WHERE target_type = 'publication'"
    )
    _replace_check(
        "moderation_complaint_case", CASE_CHECK, f"target_type IN ({TARGETS})"
    )
    _replace_check("file", "ck_file_single_owner", f"num_nonnulls({FILE_OWNERS}) <= 1")
    op.drop_column("file", "publication_id")
    op.drop_column("file", "page_id")
    op.drop_column("listing", "club_page_id")
    op.drop_table("publication_version")
    op.execute("DELETE FROM publication WHERE listing_id IS NULL")
    op.drop_constraint(op.f("ck_publication_placement"), "publication", type_="check")
    op.drop_constraint(op.f("ck_publication_lifecycle"), "publication", type_="check")
    op.drop_constraint("pk_publication", "publication", type_="primary")
    op.drop_constraint("uq_publication_listing_id", "publication", type_="unique")
    op.create_primary_key("pk_publication", "publication", ["listing_id"])
    for col in (
        "id",
        "created_at",
        "updated_at",
        "kind",
        "page_id",
        "author_id",
        "body",
        "photo_ids",
        "status",
        "hide_source",
        "moderation_decision_id",
        "edited_at",
        "pinned_until",
        "closed",
        "deleted_at",
    ):
        op.drop_column("publication", col)
    op.drop_table("community_page_editor")
    op.drop_table("community_page")
