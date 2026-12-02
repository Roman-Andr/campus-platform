"""Add complaints, their cases, complainant standing and reversible holds.

``moderation_complaint_case`` groups every open complaint about one object;
a partial unique index keeps one open case per object. A complaint copies
its reason and rules basis and the complainant's weight at filing time; the
pair of case and complainant is unique, which is the repeat policy.
``moderation_reporter_standing`` holds the reviewed and confirmed counts and
the run of rejected complaints that the weight is computed from.

``listing.held_status`` keeps the status of a listing hidden until a
decision, so the hold is released without loss. A review hidden by the
weighted hiding has no actor, so its check only refuses an actor without a
hiding moment.

Revision ID: 91a000000001
Revises: 94a000000001
"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision: str = "91a000000001"
down_revision: str | Sequence[str] | None = "427a00000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None

TARGET_TYPES = "'listing','message','review','profile'"


def upgrade() -> None:
    op.add_column(
        "listing", sa.Column("held_status", sa.String(length=16), nullable=True)
    )
    op.create_check_constraint(
        op.f("ck_listing_held_status"),
        "listing",
        "held_status IS NULL OR (status = 'hidden' AND held_status IN "
        "('active','busy','completed','cancelled','expired'))",
    )
    op.drop_constraint(
        op.f("ck_reputation_review_hidden_complete"), "reputation_review", type_="check"
    )
    op.create_check_constraint(
        op.f("ck_reputation_review_hidden_complete"),
        "reputation_review",
        "hidden_by_id IS NULL OR hidden_at IS NOT NULL",
    )

    op.create_table(
        "moderation_complaint_case",
        sa.Column("target_type", sa.String(length=16), nullable=False),
        sa.Column("target_id", sa.Uuid(), nullable=False),
        sa.Column("author_id", sa.Uuid(), nullable=False),
        sa.Column("status", sa.String(length=16), nullable=False),
        sa.Column("weight", sa.Numeric(8, 4), nullable=False),
        sa.Column("opened_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("hidden_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("hide_source", sa.String(length=16), nullable=True),
        sa.Column("hidden_by_id", sa.Uuid(), nullable=True),
        sa.Column("priority", sa.Boolean(), nullable=False),
        sa.Column("prioritized_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("decided_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("decided_by_id", sa.Uuid(), nullable=True),
        sa.Column("decision_reason", sa.Text(), nullable=True),
        sa.Column("version", sa.Integer(), nullable=False),
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint(
            f"target_type IN ({TARGET_TYPES})",
            name=op.f("ck_moderation_complaint_case_target_type"),
        ),
        sa.CheckConstraint(
            "status IN ('open','upheld','dismissed')",
            name=op.f("ck_moderation_complaint_case_status"),
        ),
        sa.CheckConstraint(
            "weight >= 0", name=op.f("ck_moderation_complaint_case_weight_non_negative")
        ),
        sa.CheckConstraint(
            "version > 0", name=op.f("ck_moderation_complaint_case_version_positive")
        ),
        sa.CheckConstraint(
            "hide_source IS NULL OR hide_source IN ('weight','headman')",
            name=op.f("ck_moderation_complaint_case_hide_source"),
        ),
        sa.CheckConstraint(
            "(hidden_at IS NULL) = (hide_source IS NULL)",
            name=op.f("ck_moderation_complaint_case_hidden_source"),
        ),
        sa.CheckConstraint(
            "priority = (prioritized_at IS NOT NULL)",
            name=op.f("ck_moderation_complaint_case_priority_time"),
        ),
        sa.CheckConstraint(
            "hidden_at IS NULL OR priority",
            name=op.f("ck_moderation_complaint_case_hidden_priority"),
        ),
        sa.CheckConstraint(
            "(status = 'open') = (decided_at IS NULL)",
            name=op.f("ck_moderation_complaint_case_decision_time"),
        ),
        sa.CheckConstraint(
            "(decided_at IS NULL) = (decided_by_id IS NULL)",
            name=op.f("ck_moderation_complaint_case_decision_actor"),
        ),
        sa.CheckConstraint(
            "(decided_at IS NULL) = (decision_reason IS NULL)",
            name=op.f("ck_moderation_complaint_case_decision_reason"),
        ),
        sa.ForeignKeyConstraint(
            ["author_id"],
            ["identity_user.id"],
            name=op.f("fk_moderation_complaint_case_author_id_identity_user"),
        ),
        sa.ForeignKeyConstraint(
            ["hidden_by_id"],
            ["identity_user.id"],
            name=op.f("fk_moderation_complaint_case_hidden_by_id_identity_user"),
        ),
        sa.ForeignKeyConstraint(
            ["decided_by_id"],
            ["identity_user.id"],
            name=op.f("fk_moderation_complaint_case_decided_by_id_identity_user"),
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_moderation_complaint_case")),
    )
    op.create_index(
        "uq_moderation_complaint_case_open_target",
        "moderation_complaint_case",
        ["target_type", "target_id"],
        unique=True,
        postgresql_where=sa.text("status = 'open'"),
    )
    op.create_index(
        "ix_moderation_complaint_case_target",
        "moderation_complaint_case",
        ["target_type", "target_id"],
    )
    op.create_index(
        "ix_moderation_complaint_case_queue",
        "moderation_complaint_case",
        ["status", "priority", "opened_at"],
    )
    op.create_index(
        "ix_moderation_complaint_case_author",
        "moderation_complaint_case",
        ["author_id", "status"],
    )

    op.create_table(
        "moderation_complaint",
        sa.Column("case_id", sa.Uuid(), nullable=False),
        sa.Column("reporter_id", sa.Uuid(), nullable=False),
        sa.Column("reason_id", sa.Uuid(), nullable=False),
        sa.Column("reason_code", sa.String(length=64), nullable=False),
        sa.Column("reason_name_ru", sa.Text(), nullable=False),
        sa.Column("reason_name_en", sa.Text(), nullable=False),
        sa.Column("rules_document_id", sa.Uuid(), nullable=False),
        sa.Column("rules_clause", sa.String(length=200), nullable=False),
        sa.Column("comment", sa.Text(), nullable=True),
        sa.Column("weight", sa.Numeric(8, 4), nullable=False),
        sa.Column("status", sa.String(length=16), nullable=False),
        sa.Column(
            "message_ids",
            postgresql.ARRAY(sa.Uuid()),
            server_default=sa.text("'{}'"),
            nullable=False,
        ),
        sa.Column("reviewed_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint(
            "status IN ('open','confirmed','rejected')",
            name=op.f("ck_moderation_complaint_status"),
        ),
        sa.CheckConstraint(
            "weight >= 0", name=op.f("ck_moderation_complaint_weight_non_negative")
        ),
        sa.CheckConstraint(
            "comment IS NULL OR char_length(comment) > 0",
            name=op.f("ck_moderation_complaint_comment_not_empty"),
        ),
        sa.ForeignKeyConstraint(
            ["case_id"],
            ["moderation_complaint_case.id"],
            name=op.f("fk_moderation_complaint_case_id_moderation_complaint_case"),
            ondelete="RESTRICT",
        ),
        sa.ForeignKeyConstraint(
            ["reporter_id"],
            ["identity_user.id"],
            name=op.f("fk_moderation_complaint_reporter_id_identity_user"),
        ),
        sa.ForeignKeyConstraint(
            ["reason_id"],
            ["moderation_complaint_reason.id"],
            name=op.f("fk_moderation_complaint_reason_id_moderation_complaint_reason"),
            ondelete="RESTRICT",
        ),
        sa.ForeignKeyConstraint(
            ["rules_document_id"],
            ["identity_document_version.id"],
            name=op.f(
                "fk_moderation_complaint_rules_document_id_identity_document_version"
            ),
            ondelete="RESTRICT",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_moderation_complaint")),
        sa.UniqueConstraint(
            "case_id",
            "reporter_id",
            name=op.f("uq_moderation_complaint_case_id_reporter_id"),
        ),
    )
    op.create_index(
        op.f("ix_moderation_complaint_case_id"), "moderation_complaint", ["case_id"]
    )
    op.create_index(
        "ix_moderation_complaint_reporter",
        "moderation_complaint",
        ["reporter_id", "created_at"],
    )

    op.create_table(
        "moderation_reporter_standing",
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("reviewed", sa.Integer(), nullable=False),
        sa.Column("confirmed", sa.Integer(), nullable=False),
        sa.Column("false_streak", sa.Integer(), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint(
            "reviewed >= 0 AND confirmed >= 0 AND confirmed <= reviewed",
            name=op.f("ck_moderation_reporter_standing_counts"),
        ),
        sa.CheckConstraint(
            "false_streak >= 0",
            name=op.f("ck_moderation_reporter_standing_false_streak"),
        ),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["identity_user.id"],
            name=op.f("fk_moderation_reporter_standing_user_id_identity_user"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint(
            "user_id", name=op.f("pk_moderation_reporter_standing")
        ),
    )


def downgrade() -> None:
    op.drop_table("moderation_reporter_standing")
    op.drop_index("ix_moderation_complaint_reporter", table_name="moderation_complaint")
    op.drop_index(
        op.f("ix_moderation_complaint_case_id"), table_name="moderation_complaint"
    )
    op.drop_table("moderation_complaint")
    op.drop_index(
        "ix_moderation_complaint_case_author", table_name="moderation_complaint_case"
    )
    op.drop_index(
        "ix_moderation_complaint_case_queue", table_name="moderation_complaint_case"
    )
    op.drop_index(
        "ix_moderation_complaint_case_target", table_name="moderation_complaint_case"
    )
    op.drop_index(
        "uq_moderation_complaint_case_open_target",
        table_name="moderation_complaint_case",
    )
    op.drop_table("moderation_complaint_case")
    # Reviews hidden without an actor cannot satisfy the former check.
    op.execute(
        "UPDATE reputation_review SET hidden_at = NULL "
        "WHERE hidden_at IS NOT NULL AND hidden_by_id IS NULL"
    )
    op.drop_constraint(
        op.f("ck_reputation_review_hidden_complete"), "reputation_review", type_="check"
    )
    op.create_check_constraint(
        op.f("ck_reputation_review_hidden_complete"),
        "reputation_review",
        "(hidden_at IS NULL) = (hidden_by_id IS NULL)",
    )
    # A held listing returns to the status it had before the hold.
    op.execute(
        "UPDATE listing SET status = held_status, held_status = NULL, "
        "hidden_reason = NULL WHERE held_status IS NOT NULL"
    )
    op.drop_constraint(op.f("ck_listing_held_status"), "listing", type_="check")
    op.drop_column("listing", "held_status")
