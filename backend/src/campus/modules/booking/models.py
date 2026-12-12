"""Resources, atomic booking groups, and slot waitlists."""

from datetime import datetime
from enum import StrEnum
from typing import Any
from uuid import UUID

from sqlalchemy import (
    CheckConstraint,
    ForeignKey,
    ForeignKeyConstraint,
    Index,
    String,
    Text,
    text,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column

from campus.core.db import Entity, LocalizedName


class Resource(LocalizedName, Entity):
    __tablename__ = "booking_resource"
    __table_args__ = (
        CheckConstraint("num_nonnulls(dormitory_id, faculty_id) <= 1", name="area"),
        CheckConstraint("meeting_capacity > 0", name="meeting_capacity"),
        CheckConstraint(
            "slot_minutes BETWEEN 1 AND 1440 AND consecutive_limit > 0"
            " AND daily_limit >= consecutive_limit",
            name="limits",
        ),
        ForeignKeyConstraint(
            ["city_id", "dormitory_id"],
            ["university_dormitory.city_id", "university_dormitory.id"],
            ondelete="RESTRICT",
        ),
        ForeignKeyConstraint(
            ["city_id", "faculty_id"],
            ["university_faculty.city_id", "university_faculty.id"],
            ondelete="RESTRICT",
        ),
    )

    city_id: Mapped[UUID] = mapped_column(
        ForeignKey("university_city.id", ondelete="RESTRICT")
    )
    dormitory_id: Mapped[UUID | None]
    faculty_id: Mapped[UUID | None]
    description: Mapped[str | None] = mapped_column(Text)
    meeting_capacity: Mapped[int | None]
    pending_change: Mapped[dict[str, Any] | None] = mapped_column(
        JSONB(none_as_null=True)
    )
    hours: Mapped[list[dict[str, int]]] = mapped_column(JSONB)
    slot_minutes: Mapped[int]
    consecutive_limit: Mapped[int]
    daily_limit: Mapped[int]
    active: Mapped[bool]
    version: Mapped[int]


class Booking(Entity):
    __tablename__ = "resource_booking"
    __table_args__ = (CheckConstraint("ends_at > starts_at", name="time_order"),)

    resource_id: Mapped[UUID] = mapped_column(
        ForeignKey("booking_resource.id", ondelete="RESTRICT"), index=True
    )
    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="RESTRICT"), index=True
    )
    starts_at: Mapped[datetime]
    ends_at: Mapped[datetime]
    slot_count: Mapped[int]
    timezone: Mapped[str] = mapped_column(String(64))
    cancelled_at: Mapped[datetime | None]
    via_assistant: Mapped[bool]


class BookedSlot(Entity):
    __tablename__ = "resource_booked_slot"
    __table_args__ = (
        Index(
            "uq_resource_booked_slot_active",
            "resource_id",
            "starts_at",
            unique=True,
            postgresql_where=text("active"),
        ),
        CheckConstraint("ends_at > starts_at", name="time_order"),
    )

    resource_id: Mapped[UUID] = mapped_column(
        ForeignKey("booking_resource.id", ondelete="RESTRICT")
    )
    booking_id: Mapped[UUID] = mapped_column(
        ForeignKey("resource_booking.id", ondelete="CASCADE"), index=True
    )
    starts_at: Mapped[datetime]
    ends_at: Mapped[datetime]
    active: Mapped[bool]


class QueueStatus(StrEnum):
    WAITING = "waiting"
    OFFERED = "offered"
    CLAIMED = "claimed"
    DECLINED = "declined"
    EXPIRED = "expired"
    LEFT = "left"
    REMOVED = "removed"


ACTIVE_QUEUE = (QueueStatus.WAITING, QueueStatus.OFFERED)


class SlotQueueEntry(Entity):
    __tablename__ = "resource_slot_queue"
    __table_args__ = (
        CheckConstraint(
            "status IN ('waiting', 'offered', 'claimed', 'declined',"
            " 'expired', 'left', 'removed')",
            name="status",
        ),
        CheckConstraint(
            "status <> 'offered' OR expires_at IS NOT NULL", name="offer_deadline"
        ),
        Index(
            "uq_resource_slot_queue_active",
            "resource_id",
            "starts_at",
            "user_id",
            unique=True,
            postgresql_where=text("status IN ('waiting', 'offered')"),
        ),
        Index(
            "uq_resource_slot_queue_offered",
            "resource_id",
            "starts_at",
            unique=True,
            postgresql_where=text("status = 'offered'"),
        ),
    )

    resource_id: Mapped[UUID] = mapped_column(
        ForeignKey("booking_resource.id", ondelete="RESTRICT")
    )
    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="RESTRICT")
    )
    starts_at: Mapped[datetime]
    status: Mapped[str] = mapped_column(String(16))
    expires_at: Mapped[datetime | None]


class QueueEvent(Entity):
    __tablename__ = "resource_slot_queue_event"

    entry_id: Mapped[UUID] = mapped_column(
        ForeignKey("resource_slot_queue.id", ondelete="CASCADE"), index=True
    )
    status: Mapped[str] = mapped_column(String(16))
