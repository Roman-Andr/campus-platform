"""Owner-scoped booking data for calendar exports."""

from dataclasses import dataclass
from datetime import datetime
from uuid import UUID

from sqlalchemy import or_
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Locale
from campus.modules.booking.models import Booking
from campus.modules.booking.service import owned_bookings


@dataclass(frozen=True, slots=True)
class CalendarBooking:
    id: UUID
    resource_name: str
    starts_at: datetime
    ends_at: datetime
    created_at: datetime
    cancelled_at: datetime | None


async def calendar_bookings(  # noqa: PLR0913 - shared owner query with optional scopes
    session: AsyncSession,
    user_id: UUID,
    locale: Locale,
    *,
    booking_id: UUID | None = None,
    cancellation_cutoff: datetime | None = None,
    active_during: tuple[datetime, datetime] | None = None,
) -> list[CalendarBooking]:
    query = owned_bookings(user_id).order_by(Booking.starts_at, Booking.id)
    if booking_id is not None:
        query = query.where(Booking.id == booking_id)
    if cancellation_cutoff is not None:
        query = query.where(
            or_(
                Booking.cancelled_at.is_(None),
                Booking.cancelled_at >= cancellation_cutoff,
            )
        )
    if active_during is not None:
        start, end = active_during
        query = query.where(
            Booking.starts_at < end,
            Booking.ends_at > start,
            Booking.cancelled_at.is_(None),
        )
    rows = await session.execute(query)
    return [
        CalendarBooking(
            id=booking.id,
            resource_name=resource.name_in(locale),
            starts_at=booking.starts_at,
            ends_at=booking.ends_at,
            created_at=booking.created_at,
            cancelled_at=booking.cancelled_at,
        )
        for booking, resource in rows
    ]
