"""Add campus resource bookings and waitlists."""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision: str = "134a00000001"
down_revision: str | Sequence[str] | None = "115a00000001"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "booking_resource",
        sa.Column("city_id", sa.Uuid(), nullable=False),
        sa.Column("dormitory_id", sa.Uuid(), nullable=True),
        sa.Column("faculty_id", sa.Uuid(), nullable=True),
        sa.Column("hours", postgresql.JSONB(), nullable=False),
        sa.Column("slot_minutes", sa.Integer(), nullable=False),
        sa.Column("consecutive_limit", sa.Integer(), nullable=False),
        sa.Column("daily_limit", sa.Integer(), nullable=False),
        sa.Column("active", sa.Boolean(), nullable=False),
        sa.Column("version", sa.Integer(), nullable=False),
        sa.Column("name_ru", sa.String(length=200), nullable=False),
        sa.Column("name_en", sa.String(length=200), nullable=False),
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint(
            "num_nonnulls(dormitory_id, faculty_id) <= 1",
            name=op.f("ck_booking_resource_area"),
        ),
        sa.CheckConstraint(
            "slot_minutes BETWEEN 1 AND 1440 AND consecutive_limit > 0"
            " AND daily_limit >= consecutive_limit",
            name=op.f("ck_booking_resource_limits"),
        ),
        sa.ForeignKeyConstraint(
            ["city_id", "dormitory_id"],
            ["university_dormitory.city_id", "university_dormitory.id"],
            name=op.f("fk_booking_resource_city_id_dormitory_id_university_dormitory"),
            ondelete="RESTRICT",
        ),
        sa.ForeignKeyConstraint(
            ["city_id", "faculty_id"],
            ["university_faculty.city_id", "university_faculty.id"],
            name=op.f("fk_booking_resource_city_id_faculty_id_university_faculty"),
            ondelete="RESTRICT",
        ),
        sa.ForeignKeyConstraint(
            ["city_id"],
            ["university_city.id"],
            name=op.f("fk_booking_resource_city_id_university_city"),
            ondelete="RESTRICT",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_booking_resource")),
    )
    op.create_table(
        "resource_booking",
        sa.Column("resource_id", sa.Uuid(), nullable=False),
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("starts_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("ends_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("slot_count", sa.Integer(), nullable=False),
        sa.Column("timezone", sa.String(length=64), nullable=False),
        sa.Column("cancelled_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("via_assistant", sa.Boolean(), nullable=False),
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint(
            "ends_at > starts_at", name=op.f("ck_resource_booking_time_order")
        ),
        sa.ForeignKeyConstraint(
            ["resource_id"],
            ["booking_resource.id"],
            name=op.f("fk_resource_booking_resource_id_booking_resource"),
            ondelete="RESTRICT",
        ),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["identity_user.id"],
            name=op.f("fk_resource_booking_user_id_identity_user"),
            ondelete="RESTRICT",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_resource_booking")),
    )
    op.create_index(
        op.f("ix_resource_booking_resource_id"),
        "resource_booking",
        ["resource_id"],
        unique=False,
    )
    op.create_index(
        op.f("ix_resource_booking_user_id"),
        "resource_booking",
        ["user_id"],
        unique=False,
    )
    op.create_table(
        "resource_slot_queue",
        sa.Column("resource_id", sa.Uuid(), nullable=False),
        sa.Column("user_id", sa.Uuid(), nullable=False),
        sa.Column("starts_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("status", sa.String(length=16), nullable=False),
        sa.Column("expires_at", sa.DateTime(timezone=True), nullable=True),
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint(
            "status <> 'offered' OR expires_at IS NOT NULL",
            name=op.f("ck_resource_slot_queue_offer_deadline"),
        ),
        sa.CheckConstraint(
            "status IN ('waiting', 'offered', 'claimed', 'declined',"
            " 'expired', 'left', 'removed')",
            name=op.f("ck_resource_slot_queue_status"),
        ),
        sa.ForeignKeyConstraint(
            ["resource_id"],
            ["booking_resource.id"],
            name=op.f("fk_resource_slot_queue_resource_id_booking_resource"),
            ondelete="RESTRICT",
        ),
        sa.ForeignKeyConstraint(
            ["user_id"],
            ["identity_user.id"],
            name=op.f("fk_resource_slot_queue_user_id_identity_user"),
            ondelete="RESTRICT",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_resource_slot_queue")),
    )
    op.create_index(
        "uq_resource_slot_queue_active",
        "resource_slot_queue",
        ["resource_id", "starts_at", "user_id"],
        unique=True,
        postgresql_where=sa.text("status IN ('waiting', 'offered')"),
    )
    op.create_index(
        "uq_resource_slot_queue_offered",
        "resource_slot_queue",
        ["resource_id", "starts_at"],
        unique=True,
        postgresql_where=sa.text("status = 'offered'"),
    )
    op.create_table(
        "resource_booked_slot",
        sa.Column("resource_id", sa.Uuid(), nullable=False),
        sa.Column("booking_id", sa.Uuid(), nullable=False),
        sa.Column("starts_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("ends_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("active", sa.Boolean(), nullable=False),
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.CheckConstraint(
            "ends_at > starts_at", name=op.f("ck_resource_booked_slot_time_order")
        ),
        sa.ForeignKeyConstraint(
            ["booking_id"],
            ["resource_booking.id"],
            name=op.f("fk_resource_booked_slot_booking_id_resource_booking"),
            ondelete="CASCADE",
        ),
        sa.ForeignKeyConstraint(
            ["resource_id"],
            ["booking_resource.id"],
            name=op.f("fk_resource_booked_slot_resource_id_booking_resource"),
            ondelete="RESTRICT",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_resource_booked_slot")),
    )
    op.create_index(
        op.f("ix_resource_booked_slot_booking_id"),
        "resource_booked_slot",
        ["booking_id"],
        unique=False,
    )
    op.create_index(
        "uq_resource_booked_slot_active",
        "resource_booked_slot",
        ["resource_id", "starts_at"],
        unique=True,
        postgresql_where=sa.text("active"),
    )
    op.create_table(
        "resource_slot_queue_event",
        sa.Column("entry_id", sa.Uuid(), nullable=False),
        sa.Column("status", sa.String(length=16), nullable=False),
        sa.Column("id", sa.Uuid(), server_default=sa.text("uuidv7()"), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(
            ["entry_id"],
            ["resource_slot_queue.id"],
            name=op.f("fk_resource_slot_queue_event_entry_id_resource_slot_queue"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_resource_slot_queue_event")),
    )
    op.create_index(
        op.f("ix_resource_slot_queue_event_entry_id"),
        "resource_slot_queue_event",
        ["entry_id"],
        unique=False,
    )


def downgrade() -> None:
    op.drop_index(
        op.f("ix_resource_slot_queue_event_entry_id"),
        table_name="resource_slot_queue_event",
    )
    op.drop_table("resource_slot_queue_event")
    op.drop_index(
        "uq_resource_booked_slot_active",
        table_name="resource_booked_slot",
        postgresql_where=sa.text("active"),
    )
    op.drop_index(
        op.f("ix_resource_booked_slot_booking_id"), table_name="resource_booked_slot"
    )
    op.drop_table("resource_booked_slot")
    op.drop_index(
        "uq_resource_slot_queue_offered",
        table_name="resource_slot_queue",
        postgresql_where=sa.text("status = 'offered'"),
    )
    op.drop_index(
        "uq_resource_slot_queue_active",
        table_name="resource_slot_queue",
        postgresql_where=sa.text("status IN ('waiting', 'offered')"),
    )
    op.drop_table("resource_slot_queue")
    op.drop_index(op.f("ix_resource_booking_user_id"), table_name="resource_booking")
    op.drop_index(
        op.f("ix_resource_booking_resource_id"), table_name="resource_booking"
    )
    op.drop_table("resource_booking")
    op.drop_table("booking_resource")
