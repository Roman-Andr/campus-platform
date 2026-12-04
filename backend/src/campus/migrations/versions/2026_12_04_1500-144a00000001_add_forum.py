"""Add forum sections and shared publication comments."""

from typing import Any

import sqlalchemy as sa
from alembic import op

revision = "144a00000001"
down_revision = "141a00000001"
branch_labels = None
depends_on = None

PLACEMENT = (
    "(kind = 'notice' AND listing_id = id AND listing_id IS NOT NULL "
    "AND page_id IS NULL AND author_id IS NULL AND body IS NULL{extra}) OR "
    "(kind = 'post' AND listing_id IS NULL AND page_id IS NOT NULL "
    "AND author_id IS NOT NULL AND body IS NOT NULL{extra})"
)
TOPIC = (
    " OR (kind = 'topic' AND listing_id IS NULL AND page_id IS NULL "
    "AND author_id IS NOT NULL AND body IS NOT NULL "
    "AND forum_section_id IS NOT NULL AND title IS NOT NULL)"
)
CASE = "moderation_complaint_case"
TARGETS = "'listing','message','review','profile','publication'"


def _checks(placement: str, targets: str) -> None:
    for table, name, expression in (
        ("publication", "ck_publication_placement", placement),
        (
            CASE,
            "ck_moderation_complaint_case_target_type",
            f"target_type IN ({targets})",
        ),
    ):
        op.drop_constraint(op.f(name), table, type_="check")
        op.create_check_constraint(op.f(name), table, expression)


def _identity() -> tuple[sa.Column[Any], ...]:
    return (
        sa.Column("id", sa.Uuid(), primary_key=True, server_default=sa.func.uuidv7()),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
    )


def upgrade() -> None:
    sections = op.create_table(
        "forum_section",
        *_identity(),
        sa.Column("name", sa.String(), nullable=False),
        sa.Column("name_ru", sa.String(), nullable=False),
        sa.Column("dormitory_id", sa.Uuid(), sa.ForeignKey("university_dormitory.id")),
        sa.Column("faculty_id", sa.Uuid(), sa.ForeignKey("university_faculty.id")),
        sa.Column("archived", sa.Boolean(), nullable=False),
        sa.CheckConstraint("dormitory_id IS NULL OR faculty_id IS NULL", name="scope"),
    )
    op.bulk_insert(
        sections,
        [
            {
                "id": sa.literal_column(
                    f"'144a0000-0000-4000-8000-{index:012d}'::uuid"
                ),
                "created_at": sa.literal_column("now()"),
                "updated_at": sa.literal_column("now()"),
                "name": name,
                "name_ru": name_ru,
                "archived": False,
            }
            for index, (name, name_ru) in enumerate(
                [
                    ("Study", "Учёба"),
                    ("Everyday life", "Быт"),
                    ("Leisure", "Досуг"),
                    ("Dormitories", "Общежития"),
                ],
                start=1,
            )
        ],
        multiinsert=False,
    )
    op.add_column("publication", sa.Column("forum_section_id", sa.Uuid()))
    op.create_foreign_key(
        "fk_publication_forum_section_id_forum_section",
        "publication",
        "forum_section",
        ["forum_section_id"],
        ["id"],
    )
    op.add_column("publication", sa.Column("title", sa.String()))
    op.add_column(
        "publication",
        sa.Column("solved", sa.Boolean(), nullable=False, server_default=sa.false()),
    )
    op.alter_column("publication", "solved", server_default=None)
    op.add_column("publication_version", sa.Column("title", sa.String()))
    op.create_index(
        "ix_publication_forum_section",
        "publication",
        ["forum_section_id", "created_at", "id"],
    )
    _checks(
        PLACEMENT.format(extra=" AND forum_section_id IS NULL AND title IS NULL")
        + TOPIC,
        TARGETS + ",'comment'",
    )
    op.create_table(
        "publication_comment",
        *_identity(),
        sa.Column(
            "publication_id",
            sa.Uuid(),
            sa.ForeignKey("publication.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("parent_id", sa.Uuid()),
        sa.Column("author_id", sa.Uuid(), sa.ForeignKey("identity_user.id")),
        sa.Column("body", sa.String()),
        sa.Column("status", sa.String(16), nullable=False),
        sa.Column("hide_source", sa.String(16)),
        sa.Column("moderation_decision_id", sa.Uuid()),
        sa.Column("edited_at", sa.DateTime(timezone=True)),
        sa.Column("deleted_at", sa.DateTime(timezone=True)),
        sa.UniqueConstraint("publication_id", "id"),
        sa.ForeignKeyConstraint(
            ["publication_id", "parent_id"],
            ["publication_comment.publication_id", "publication_comment.id"],
            ondelete="CASCADE",
        ),
        sa.CheckConstraint("parent_id IS DISTINCT FROM id", name="parent"),
        sa.CheckConstraint(
            "status IN ('published', 'hidden', 'deleted') "
            "AND (status = 'hidden') = (hide_source IS NOT NULL) "
            "AND (status = 'deleted') = (deleted_at IS NOT NULL) "
            "AND (hide_source IS NULL OR hide_source IN "
            "('automatic', 'headman', 'moderator', 'editor')) "
            "AND (body IS NOT NULL OR status = 'deleted')",
            name="lifecycle",
        ),
    )
    for label, columns in (
        ("author_created", ["author_id", "created_at"]),
        ("thread", ["publication_id", "created_at", "id"]),
        ("parent", ["publication_id", "parent_id"]),
        ("deleted", ["deleted_at"]),
    ):
        op.create_index(
            f"ix_publication_comment_{label}", "publication_comment", columns
        )
    op.create_table(
        "publication_comment_version",
        *_identity(),
        sa.Column(
            "comment_id",
            sa.Uuid(),
            sa.ForeignKey("publication_comment.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("body", sa.String(), nullable=False),
    )
    op.create_index(
        "ix_publication_comment_version_comment_id",
        "publication_comment_version",
        ["comment_id"],
    )
    op.create_index(
        "ix_publication_comment_version_created",
        "publication_comment_version",
        ["created_at"],
    )


def downgrade() -> None:
    op.execute(
        "DELETE FROM moderation_complaint WHERE case_id IN "
        "(SELECT id FROM moderation_complaint_case WHERE target_type = 'comment')"
    )
    op.execute("DELETE FROM moderation_complaint_case WHERE target_type = 'comment'")
    op.drop_table("publication_comment_version")
    op.drop_table("publication_comment")
    op.execute("DELETE FROM publication WHERE kind = 'topic'")
    _checks(PLACEMENT.format(extra=""), TARGETS)
    op.drop_index("ix_publication_forum_section", table_name="publication")
    op.drop_column("publication_version", "title")
    op.drop_column("publication", "solved")
    op.drop_column("publication", "title")
    op.drop_column("publication", "forum_section_id")
    op.drop_table("forum_section")
