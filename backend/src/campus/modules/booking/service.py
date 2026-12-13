"""Booking policies. Every mutation of a resource holds its row lock."""

from datetime import UTC, datetime
from itertools import pairwise
from uuid import UUID
from zoneinfo import ZoneInfo

from sqlalchemy import ColumnElement, Select, and_, false, or_, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.web.problems import NOT_FOUND, ProblemError, ProblemType
from campus.core.web.routing import member_action_actor
from campus.modules.booking.grid import Slot, slots_for_day
from campus.modules.booking.models import BookedSlot, Booking, Resource
from campus.modules.identity import FORBIDDEN, AreaKind, User, confirmed_areas
from campus.modules.notifications import cancel_reminders, schedule_reminders
from campus.modules.university import AccountType, City

INVALID_SLOT = ProblemType(
    "booking_invalid_slot",
    422,
    N_("Choose future consecutive slots on the resource grid."),
)
LIMIT = ProblemType(
    "booking_slot_limit",
    409,
    N_("This booking exceeds the resource's consecutive or daily slot limit."),
)
BUSY = ProblemType(
    "booking_slot_busy",
    409,
    N_("The slot is unavailable"),
    N_("Choose a free slot or join the waitlist for an occupied slot."),
)
STARTED = ProblemType(
    "booking_started", 409, N_("Only an upcoming booking can be cancelled.")
)
BOOKING_REMINDER = N_("Your resource booking starts soon.")


async def resource_and_zone(
    session: AsyncSession, resource_id: UUID, *, lock: bool = False
) -> tuple[Resource, ZoneInfo]:
    query = (
        select(Resource, City.timezone)
        .join(City, City.id == Resource.city_id)
        .where(Resource.id == resource_id)
    )
    if lock:
        query = query.with_for_update(of=Resource)
    row = (await session.execute(query)).one_or_none()
    if row is None:
        raise ProblemError(NOT_FOUND)
    resource, timezone = row
    return resource, ZoneInfo(timezone)


async def permitted_areas(session: AsyncSession, user_id: UUID) -> ColumnElement[bool]:
    user = await session.get(User, user_id)
    if user is None or user.account_type != AccountType.STUDENT:
        raise ProblemError(FORBIDDEN)
    areas = await confirmed_areas(session, user)
    return or_(
        and_(Resource.dormitory_id.is_(None), Resource.faculty_id.is_(None)),
        Resource.dormitory_id == areas[AreaKind.DORMITORY]
        if AreaKind.DORMITORY in areas
        else false(),
        Resource.faculty_id == areas[AreaKind.FACULTY]
        if AreaKind.FACULTY in areas
        else false(),
    )


async def require_bookable(
    session: AsyncSession, user_id: UUID, resource: Resource
) -> None:
    area = await permitted_areas(session, user_id)
    if not resource.active or not await session.scalar(
        select(Resource.id).where(Resource.id == resource.id, area)
    ):
        raise ProblemError(NOT_FOUND)


def owned_bookings(user_id: UUID) -> Select[Booking, Resource]:
    return (
        select(Booking, Resource)
        .join(Resource, Booking.resource_id == Resource.id)
        .where(Booking.user_id == user_id)
    )


def select_slots(
    resource: Resource, zone: ZoneInfo, start: datetime, count: int
) -> list[Slot]:
    start = start.astimezone(UTC)
    if start <= clock.now() or count > resource.consecutive_limit:
        raise ProblemError(
            LIMIT if count > resource.consecutive_limit else INVALID_SLOT
        )
    try:
        day = start.astimezone(zone).date()
        slots = slots_for_day(resource.hours, resource.slot_minutes, zone, day)
    except OverflowError as exc:
        raise ProblemError(INVALID_SLOT) from exc
    for index, slot in enumerate(slots):
        if slot.starts_at == start:
            selected = slots[index : index + count]
            if len(selected) == count and all(
                left.ends_at == right.starts_at for left, right in pairwise(selected)
            ):
                return selected
            break
    raise ProblemError(INVALID_SLOT)


def occupied_slots(
    resource_id: UUID, start: datetime, end: datetime
) -> tuple[ColumnElement[bool], ...]:
    return (
        BookedSlot.resource_id == resource_id,
        BookedSlot.active.is_(True),
        BookedSlot.starts_at < end,
        BookedSlot.ends_at > start,
    )


async def has_occupied_slot(
    session: AsyncSession, resource_id: UUID, start: datetime, end: datetime
) -> bool:
    query = select(BookedSlot.id).where(*occupied_slots(resource_id, start, end))
    return (await session.scalar(query.limit(1))) is not None


async def user_booked_slots(
    session: AsyncSession, resource_id: UUID, user_id: UUID
) -> list[BookedSlot]:
    return list(
        await session.scalars(
            select(BookedSlot)
            .join(Booking, Booking.id == BookedSlot.booking_id)
            .where(
                BookedSlot.resource_id == resource_id,
                BookedSlot.active.is_(True),
                Booking.user_id == user_id,
            )
        )
    )


def check_limits(
    resource: Resource, zone: ZoneInfo, slots: list[Slot], existing: list[BookedSlot]
) -> None:
    start, end = slots[0].starts_at, slots[-1].ends_at
    day = start.astimezone(zone).date()
    daily = len(slots) + sum(
        slot.starts_at.astimezone(zone).date() == day for slot in existing
    )
    if daily > resource.daily_limit:
        raise ProblemError(LIMIT)
    by_start = {slot.starts_at: slot.ends_at for slot in existing}
    by_end = {slot.ends_at: slot.starts_at for slot in existing}
    consecutive = len(slots)
    while start in by_end:
        start = by_end[start]
        consecutive += 1
    while end in by_start:
        end = by_start[end]
        consecutive += 1
    if consecutive > resource.consecutive_limit:
        raise ProblemError(LIMIT)


async def enforce_limits(
    session: AsyncSession,
    resource: Resource,
    user_id: UUID,
    zone: ZoneInfo,
    slots: list[Slot],
) -> None:
    existing = await user_booked_slots(session, resource.id, user_id)
    check_limits(resource, zone, slots, existing)


async def add_booking(  # noqa: PLR0913, PLR0917 - booking context
    session: AsyncSession,
    settings: Settings,
    resource: Resource,
    user_id: UUID,
    zone: ZoneInfo,
    slots: list[Slot],
) -> Booking:
    start, end = slots[0].starts_at, slots[-1].ends_at
    if await has_occupied_slot(session, resource.id, start, end):
        raise ProblemError(BUSY)
    await enforce_limits(session, resource, user_id, zone, slots)
    booking = Booking(
        resource_id=resource.id,
        user_id=user_id,
        starts_at=start,
        ends_at=end,
        slot_count=len(slots),
        timezone=zone.key,
        via_assistant=member_action_actor.get() == user_id,
    )
    session.add(booking)
    await session.flush()
    session.add_all(
        BookedSlot(
            resource_id=resource.id,
            booking_id=booking.id,
            starts_at=slot.starts_at,
            ends_at=slot.ends_at,
            active=True,
        )
        for slot in slots
    )
    await schedule_reminders(
        session,
        settings,
        key=f"booking:{booking.id}",
        category="booking",
        object_id=booking.id,
        recipients={user_id},
        starts_at=start,
        message=BOOKING_REMINDER,
    )
    return booking


async def cancel_booking(session: AsyncSession, booking: Booking) -> list[datetime]:
    if booking.cancelled_at is not None:
        return []
    if booking.starts_at <= clock.now():
        raise ProblemError(STARTED)
    booking.cancelled_at = clock.now()
    starts = await session.scalars(
        update(BookedSlot)
        .where(BookedSlot.booking_id == booking.id)
        .values(active=False)
        .returning(BookedSlot.starts_at)
    )
    await cancel_reminders(session, f"booking:{booking.id}")
    return sorted(starts)
