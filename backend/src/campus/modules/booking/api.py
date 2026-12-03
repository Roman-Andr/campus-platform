"""Resource management, booking, and slot waitlist endpoints."""

from collections import defaultdict
from collections.abc import Sequence
from datetime import date, datetime, timedelta
from typing import Annotated, Literal
from uuid import UUID
from zoneinfo import ZoneInfo

from fastapi import Request
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import ColumnElement, and_, false, or_, select, true
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.audit import record_action
from campus.core.i18n import N_
from campus.core.web import DbSession, ProblemError, api_router, request_locale
from campus.core.web.auth import CurrentUser
from campus.core.web.datetimes import Instant
from campus.core.web.problems import NOT_FOUND, ProblemType
from campus.modules.booking import queue
from campus.modules.booking.grid import (
    MINUTES_PER_DAY,
    ResourceInput,
    Slot,
    slots_for_day,
)
from campus.modules.booking.models import (
    ACTIVE_QUEUE,
    BookedSlot,
    Booking,
    QueueStatus,
    Resource,
    SlotQueueEntry,
)
from campus.modules.booking.service import (
    BUSY,
    INVALID_SLOT,
    add_booking,
    cancel_booking,
    occupied_slots,
    permitted_areas,
    require_bookable,
    resource_and_zone,
    select_slots,
)
from campus.modules.identity import Permissions, Role
from campus.modules.university import City, Dormitory, Faculty

router = api_router(tags=["booking"])
RESOURCE_IN_USE = ProblemType(
    "booking_resource_in_use",
    409,
    N_("The resource has upcoming bookings or waitlist entries."),
    N_("Wait until current commitments end before changing the schedule or area."),
)


class ResourceSummary(BaseModel):
    id: UUID
    name: str
    timezone: str
    consecutive_limit: int
    version: int


class ResourceCatalog(BaseModel):
    items: list[ResourceSummary]


class ResourceDetails(ResourceInput):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    version: int


class ManagedResources(BaseModel):
    items: list[ResourceDetails]


class QueuePosition(BaseModel):
    id: UUID
    position: int
    expires_at: Instant | None


class ResourceSlot(BaseModel):
    starts_at: Instant
    ends_at: Instant
    available: bool
    booked_by_me: bool
    can_join_waitlist: bool
    queue: QueuePosition | None


class SlotGrid(BaseModel):
    resource: ResourceSummary
    day: date
    slots: list[ResourceSlot]


class SlotSelection(BaseModel):
    starts_at: Instant


class BookSlots(SlotSelection):
    slot_count: Annotated[int, Field(gt=0, le=MINUTES_PER_DAY)] = 1


class QueueReply(SlotSelection):
    entry_id: UUID
    decision: Literal["accept", "decline", "leave"]


class BookingOutput(BaseModel):
    id: UUID
    resource_id: UUID
    resource_name: str
    timezone: str
    starts_at: Instant
    ends_at: Instant
    slot_count: int
    cancelled_at: Instant | None
    can_cancel: bool


class MyBookings(BaseModel):
    items: list[BookingOutput]


def summary(resource: Resource, zone: ZoneInfo, request: Request) -> ResourceSummary:
    return ResourceSummary(
        id=resource.id,
        name=resource.name_in(request_locale(request)),
        timezone=zone.key,
        consecutive_limit=resource.consecutive_limit,
        version=resource.version,
    )


def output(booking: Booking, resource: Resource, request: Request) -> BookingOutput:
    return BookingOutput(
        id=booking.id,
        resource_id=resource.id,
        resource_name=resource.name_in(request_locale(request)),
        timezone=booking.timezone,
        starts_at=booking.starts_at,
        ends_at=booking.ends_at,
        slot_count=booking.slot_count,
        cancelled_at=booking.cancelled_at,
        can_cancel=booking.cancelled_at is None and booking.starts_at > clock.now(),
    )


@router.get("/resources")
async def list_booking_resources(
    request: Request, session: DbSession, principal: CurrentUser
) -> ResourceCatalog:
    """List active resources in your university and verified areas."""
    area = await permitted_areas(session, principal.user_id)
    rows = await session.execute(
        select(Resource, City.timezone)
        .join(
            City,
            City.id == Resource.city_id,
        )
        .where(Resource.active.is_(True), area)
        .order_by(Resource.name_column(request_locale(request)), Resource.id)
    )
    return ResourceCatalog(
        items=[summary(resource, ZoneInfo(zone), request) for resource, zone in rows]
    )


@router.get("/resources/managed")
async def list_managed_booking_resources(
    session: DbSession, permissions: Permissions
) -> ManagedResources:
    """List active and archived resources within the caller's management scope."""
    area = management_filter(permissions)
    resources = await session.scalars(
        select(Resource).where(area).order_by(Resource.id)
    )
    return ManagedResources(
        items=[ResourceDetails.model_validate(row) for row in resources]
    )


@router.get("/resources/{resource_id}")
async def get_booking_resource(
    resource_id: UUID, request: Request, session: DbSession, principal: CurrentUser
) -> ResourceSummary:
    """Read a visible active resource and the campus time zone used for booking."""
    resource, zone = await resource_and_zone(session, resource_id)
    await require_bookable(session, principal.user_id, resource)
    return summary(resource, zone, request)


def require_management(
    permissions: Permissions, dormitory_id: UUID | None, faculty_id: UUID | None
) -> None:
    if any(role.role == Role.ADMINISTRATOR for role in permissions.roles):
        return
    permissions.require_scope(dormitory_id=dormitory_id, faculty_id=faculty_id)


def management_filter(permissions: Permissions) -> ColumnElement[bool]:
    if any(role.role == Role.ADMINISTRATOR for role in permissions.roles):
        return true()
    permissions.require_role(Role.HEADMAN)
    return or_(
        false(),
        *(
            and_(
                Resource.dormitory_id == role.dormitory_id,
                Resource.faculty_id == role.faculty_id,
            )
            for role in permissions.roles
            if role.role == Role.HEADMAN
        ),
    )


async def validate_area(session: AsyncSession, body: ResourceInput) -> None:
    if await session.get(City, body.city_id) is None:
        raise ProblemError(NOT_FOUND)
    if body.dormitory_id is not None and not await session.scalar(
        select(Dormitory.id).where(
            Dormitory.id == body.dormitory_id,
            Dormitory.city_id == body.city_id,
        )
    ):
        raise ProblemError(NOT_FOUND)
    if body.faculty_id is not None and not await session.scalar(
        select(Faculty.id).where(
            Faculty.id == body.faculty_id,
            Faculty.city_id == body.city_id,
        )
    ):
        raise ProblemError(NOT_FOUND)


@router.post("/resources", status_code=201)
async def create_booking_resource(
    body: ResourceInput, session: DbSession, permissions: Permissions
) -> ResourceDetails:
    """Create a resource in the caller's management scope."""
    require_management(permissions, body.dormitory_id, body.faculty_id)
    await validate_area(session, body)
    resource = Resource(**body.model_dump(), version=1)
    session.add(resource)
    await session.flush()
    await record_action(
        session,
        actor_id=permissions.user_id,
        action="booking.resource.create",
        object_type="resource",
        object_id=resource.id,
    )
    return ResourceDetails.model_validate(resource)


async def has_commitments(session: AsyncSession, resource_id: UUID) -> bool:
    now = clock.now()
    booked = await session.scalar(
        select(Booking.id)
        .where(
            Booking.resource_id == resource_id,
            Booking.cancelled_at.is_(None),
            Booking.ends_at > now,
        )
        .limit(1)
    )
    queued = await session.scalar(
        select(SlotQueueEntry.id)
        .where(
            SlotQueueEntry.resource_id == resource_id,
            SlotQueueEntry.status.in_(ACTIVE_QUEUE),
            SlotQueueEntry.starts_at > now,
        )
        .limit(1)
    )
    return booked is not None or queued is not None


@router.put("/resources/{resource_id}")
async def update_booking_resource(
    resource_id: UUID, body: ResourceInput, session: DbSession, permissions: Permissions
) -> ResourceDetails:
    """Replace resource settings or archive it while preserving existing bookings."""
    permissions.require_role(Role.HEADMAN, Role.ADMINISTRATOR)
    resource, _zone = await resource_and_zone(session, resource_id, lock=True)
    require_management(permissions, resource.dormitory_id, resource.faculty_id)
    require_management(permissions, body.dormitory_id, body.faculty_id)
    await validate_area(session, body)
    changes = {
        key: value
        for key, value in body.model_dump().items()
        if getattr(resource, key) != value
    }
    if changes.keys() - {"name_ru", "name_en", "active"} and await has_commitments(
        session, resource.id
    ):
        raise ProblemError(RESOURCE_IN_USE)
    for key, value in changes.items():
        setattr(resource, key, value)
    if changes:
        resource.version += 1
        if not resource.active:
            await queue.archive_queue(session, resource)
        await record_action(
            session,
            actor_id=permissions.user_id,
            action="booking.resource.update",
            object_type="resource",
            object_id=resource.id,
        )
    return ResourceDetails.model_validate(resource)


def describe_slot(  # noqa: PLR0913, PLR0917 - slot projection context
    slot: Slot,
    occupied: Sequence[tuple[BookedSlot, UUID]],
    pending: list[SlotQueueEntry],
    user_id: UUID,
    now: datetime,
    lead: timedelta,
) -> ResourceSlot:
    offered = bool(pending) and slot.starts_at - lead > now
    owners = {
        owner
        for booked, owner in occupied
        if booked.starts_at < slot.ends_at and booked.ends_at > slot.starts_at
    }
    own = next(
        (
            QueuePosition(id=entry.id, position=position, expires_at=entry.expires_at)
            for position, entry in enumerate(pending, start=1)
            if entry.user_id == user_id
        ),
        None,
    )
    return ResourceSlot(
        starts_at=slot.starts_at,
        ends_at=slot.ends_at,
        available=slot.starts_at > now and not (owners or offered),
        booked_by_me=user_id in owners,
        can_join_waitlist=slot.starts_at > now
        and bool(owners or offered)
        and user_id not in owners
        and own is None,
        queue=own,
    )


@router.get("/resources/{resource_id}/slots")
async def get_resource_slots(  # noqa: PLR0913, PLR0917 - request inputs
    resource_id: UUID,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
    day: date | None = None,
    available_only: bool = False,
) -> SlotGrid:
    """Read the local-day grid, optionally limiting it to free future slots."""
    resource, zone = await resource_and_zone(session, resource_id)
    await require_bookable(session, principal.user_id, resource)
    now = clock.now()
    day = day or now.astimezone(zone).date()
    try:
        slots = slots_for_day(resource.hours, resource.slot_minutes, zone, day)
    except OverflowError as exc:
        raise ProblemError(INVALID_SLOT) from exc
    result: list[ResourceSlot] = []
    if slots:
        occupied = (
            (
                await session.execute(
                    select(BookedSlot, Booking.user_id)
                    .join(Booking, Booking.id == BookedSlot.booking_id)
                    .where(
                        *occupied_slots(
                            resource.id, slots[0].starts_at, slots[-1].ends_at
                        )
                    )
                )
            )
            .tuples()
            .all()
        )
        pending: dict[datetime, list[SlotQueueEntry]] = defaultdict(list)
        entries = await queue.active_entries(
            session, resource.id, slots[0].starts_at, slots[-1].starts_at
        )
        for entry in entries:
            if entry.starts_at > now and (
                entry.expires_at is None or entry.expires_at > now
            ):
                pending[entry.starts_at].append(entry)
        lead = request.app.state.settings.listing_open_to_all_before
        result = [
            describe_slot(
                slot, occupied, pending[slot.starts_at], principal.user_id, now, lead
            )
            for slot in slots
        ]
    return SlotGrid(
        resource=summary(resource, zone, request),
        day=day,
        slots=[slot for slot in result if slot.available] if available_only else result,
    )


@router.post("/resources/{resource_id}/bookings", status_code=201)
async def book_resource_slot(
    resource_id: UUID,
    body: BookSlots,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
) -> BookingOutput:
    """Atomically book one or more consecutive slots starting at an explicit instant."""
    resource, zone = await resource_and_zone(session, resource_id, lock=True)
    await require_bookable(session, principal.user_id, resource)
    slots = select_slots(resource, zone, body.starts_at, body.slot_count)
    timing = queue.offer_timing(request.app.state.settings)
    for slot in slots:
        if await queue.advance(session, resource, slot.starts_at, timing) is not None:
            raise ProblemError(BUSY)
    booking = await add_booking(
        session, request.app.state.settings, resource, principal.user_id, zone, slots
    )
    return output(booking, resource, request)


@router.get("/me/resource-bookings")
async def my_resource_bookings(
    request: Request, session: DbSession, principal: CurrentUser
) -> MyBookings:
    """Read your own resource bookings, including past and cancelled bookings."""
    rows = await session.execute(
        select(Booking, Resource)
        .join(
            Resource,
            Booking.resource_id == Resource.id,
        )
        .where(Booking.user_id == principal.user_id)
        .order_by(Booking.starts_at.desc(), Booking.id.desc())
    )
    return MyBookings(
        items=[output(booking, resource, request) for booking, resource in rows]
    )


@router.post("/me/resource-bookings/{booking_id}/cancel")
async def cancel_resource_booking(
    booking_id: UUID, request: Request, session: DbSession, principal: CurrentUser
) -> BookingOutput:
    """Cancel your upcoming booking and release all its slots in one transaction."""
    query = select(Booking).where(
        Booking.id == booking_id, Booking.user_id == principal.user_id
    )
    booking = await session.scalar(query)
    if booking is None:
        raise ProblemError(NOT_FOUND)
    resource, _zone = await resource_and_zone(session, booking.resource_id, lock=True)
    await session.refresh(booking)
    timing = queue.offer_timing(request.app.state.settings)
    for start in await cancel_booking(session, booking):
        await queue.advance(session, resource, start, timing)
    return output(booking, resource, request)


@router.post("/resources/{resource_id}/slot-queue", status_code=201)
async def join_resource_slot_queue(
    resource_id: UUID,
    body: SlotSelection,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
) -> QueuePosition:
    """Join the FIFO waitlist for one occupied slot."""
    resource, zone = await resource_and_zone(session, resource_id, lock=True)
    await require_bookable(session, principal.user_id, resource)
    (slot,) = select_slots(resource, zone, body.starts_at, 1)
    entry = await queue.join(
        session, resource, principal.user_id, slot.starts_at, request.app.state.settings
    )
    entries = await queue.active_entries(
        session, resource.id, slot.starts_at, slot.starts_at
    )
    return QueuePosition(id=entry.id, position=len(entries), expires_at=None)


class QueueReplyResult(BaseModel):
    booking: BookingOutput | None = None


@router.post("/resources/{resource_id}/slot-queue/reply")
async def reply_to_resource_slot_queue(
    resource_id: UUID,
    body: QueueReply,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
) -> QueueReplyResult:
    """Leave your queue or explicitly accept or decline your current offer."""
    resource, zone = await resource_and_zone(session, resource_id, lock=True)
    await require_bookable(session, principal.user_id, resource)
    (slot,) = select_slots(resource, zone, body.starts_at, 1)
    timing = queue.offer_timing(request.app.state.settings)
    entries = await queue.active_entries(
        session, resource.id, slot.starts_at, slot.starts_at
    )
    entry = next(
        (
            entry
            for entry in entries
            if entry.user_id == principal.user_id and entry.id == body.entry_id
        ),
        None,
    )
    if entry is None:
        raise ProblemError(queue.MISSING)
    if body.decision == "leave":
        queue.transition(session, entry, QueueStatus.LEFT)
    elif entry.expires_at is None or entry.expires_at <= clock.now():
        raise ProblemError(queue.NO_OFFER)
    elif body.decision == "accept":
        booking = await add_booking(
            session,
            request.app.state.settings,
            resource,
            principal.user_id,
            zone,
            [slot],
        )
        queue.transition(session, entry, QueueStatus.CLAIMED)
        return QueueReplyResult(booking=output(booking, resource, request))
    else:
        queue.transition(session, entry, QueueStatus.DECLINED)
    await queue.advance(session, resource, slot.starts_at, timing)
    return QueueReplyResult()
