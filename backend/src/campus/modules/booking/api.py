"""Resource management, booking, and slot waitlist endpoints."""

from collections import defaultdict
from collections.abc import Iterable, Sequence
from datetime import date, datetime, timedelta
from itertools import pairwise
from typing import Annotated, Literal
from uuid import UUID, uuid4
from zoneinfo import ZoneInfo

from fastapi import Query, Request
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import ColumnElement, and_, false, func, or_, select, true
from sqlalchemy.engine import Row
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.audit import record_action
from campus.core.deadlines import deadline_handlers, schedule_deadline
from campus.core.i18n import N_, translate
from campus.core.jobs import JobInfo
from campus.core.web import DbSession, ProblemError, api_router, request_locale
from campus.core.web.auth import CurrentUser
from campus.core.web.datetimes import Instant
from campus.core.web.problems import (
    NOT_FOUND,
    VALIDATION_FAILED,
    FieldError,
    ProblemType,
)
from campus.core.web.routing import member_action_actor
from campus.modules.booking import queue
from campus.modules.booking.grid import (
    MAX_MEETING_CAPACITY,
    MINUTES_PER_DAY,
    ResourceInput,
    ResourceSchedule,
    Slot,
    slots_for_day,
)
from campus.modules.booking.meeting import (
    MEETING_OPTION_LIMIT,
    MEETING_ROOM_UNAVAILABLE,
    MeetingOption,
    MeetingOptions,
    MeetingSearch,
    shared_room,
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
    LIMIT,
    add_booking,
    cancel_booking,
    check_limits,
    occupied_slots,
    owned_bookings,
    permitted_areas,
    require_bookable,
    resource_and_zone,
    select_slots,
    user_booked_slots,
)
from campus.modules.identity import (
    PermissionContext,
    Permissions,
    Role,
    User,
    user_roles,
)
from campus.modules.university import City, Dormitory, Faculty

router = api_router(tags=["booking"])
RESOURCE_IN_USE = ProblemType(
    "booking_resource_in_use",
    409,
    N_("The resource has upcoming bookings or waitlist entries."),
    N_("Wait until current commitments end before changing the schedule or area."),
)
RESOURCE_STALE = ProblemType(
    "booking_resource_stale",
    409,
    N_("The resource has changed."),
    N_("Reload the resource before editing it again."),
)
BOOKING_ALREADY_CANCELLED = ProblemType(
    "booking_already_cancelled", 409, N_("This booking was already cancelled.")
)
APPLY_RESOURCE_CHANGE = "booking.apply_resource_change"


class ResourceSummary(BaseModel):
    id: UUID
    name: str
    timezone: str
    consecutive_limit: int
    version: int
    meeting_capacity: int | None = Field(
        default=None,
        exclude_if=lambda value: value is None,
        description="Verified number of seats for a meeting room, if configured.",
    )


class ResourceCatalog(BaseModel):
    items: list[ResourceSummary]


class PendingResourceChange(BaseModel):
    effective_at: Instant
    settings: ResourceSchedule


class DeferredChange(PendingResourceChange):
    token: UUID
    actor_id: UUID


class ResourceDetails(ResourceInput):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    version: int
    pending_change: PendingResourceChange | None = None


class ManagedArea(BaseModel):
    city_id: UUID
    dormitory_id: UUID | None = None
    faculty_id: UUID | None = None
    name: str
    timezone: str


class ManagedResources(BaseModel):
    items: list[ResourceDetails]
    areas: list[ManagedArea]


class ManagedResourceFilter(BaseModel):
    active: bool | None = None
    city_id: UUID | None = None
    dormitory_id: UUID | None = None
    faculty_id: UUID | None = None
    area_kind: Literal["university", "dormitory", "faculty"] | None = None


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
    meeting_size: (
        Annotated[
            int,
            Field(
                strict=True,
                ge=1,
                le=MAX_MEETING_CAPACITY,
                description="Book a shared campus meeting room for this many people.",
            ),
        ]
        | None
    ) = None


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
        meeting_capacity=resource.meeting_capacity,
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
    request: Request,
    session: DbSession,
    permissions: Permissions,
    filters: Annotated[ManagedResourceFilter, Query()],
) -> ManagedResources:
    """List active and archived resources within the caller's management scope."""
    query = select(Resource).where(management_filter(permissions))
    for column, value in (
        (Resource.active, filters.active),
        (Resource.city_id, filters.city_id),
        (Resource.dormitory_id, filters.dormitory_id),
        (Resource.faculty_id, filters.faculty_id),
    ):
        if value is not None:
            query = query.where(column == value)
    match filters.area_kind:
        case "university":
            query = query.where(
                Resource.dormitory_id.is_(None), Resource.faculty_id.is_(None)
            )
        case "dormitory":
            query = query.where(Resource.dormitory_id.is_not(None))
        case "faculty":
            query = query.where(Resource.faculty_id.is_not(None))
    locale = request_locale(request)
    resources = await session.scalars(
        query.order_by(Resource.name_column(locale), Resource.id)
    )
    areas: list[ManagedArea] = []
    area_models: tuple[tuple[type[Dormitory] | type[Faculty], str], ...] = (
        (Dormitory, "dormitory_id"),
        (Faculty, "faculty_id"),
    )
    for model, field in area_models:
        ids = {
            area_id
            for role in permissions.roles
            if role.role == Role.HEADMAN
            and (area_id := getattr(role, field)) is not None
        }
        if ids:
            rows = await session.execute(
                select(
                    model.id, model.city_id, model.name_column(locale), City.timezone
                )
                .join(City, City.id == model.city_id)
                .where(model.id.in_(ids))
            )
            areas.extend(
                ManagedArea(
                    city_id=city_id,
                    name=name,
                    timezone=zone,
                    dormitory_id=area_id if model is Dormitory else None,
                    faculty_id=area_id if model is Faculty else None,
                )
                for area_id, city_id, name, zone in rows
            )
    return ManagedResources(
        items=[ResourceDetails.model_validate(row) for row in resources],
        areas=sorted(areas, key=lambda area: area.name),
    )


async def member_resource(
    session: AsyncSession,
    resource_id: UUID,
    principal: CurrentUser,
    *,
    lock: bool = False,
) -> tuple[Resource, ZoneInfo]:
    resource, zone = await resource_and_zone(session, resource_id, lock=lock)
    await require_bookable(session, principal.user_id, resource)
    return resource, zone


@router.get("/resources/meeting-options")
async def find_meeting_options(
    request: Request,
    session: DbSession,
    principal: CurrentUser,
    search: Annotated[MeetingSearch, Query()],
) -> MeetingOptions:
    """Find up to three available, verified rooms at the user's campus."""
    access = await permitted_areas(session, principal.user_id)
    user = await session.get(User, principal.user_id)
    if user is None or user.city_id is None:
        return MeetingOptions(items=[])
    limit = request.app.state.settings.assistant_meeting_room_scan_limit
    rooms = (
        await session.execute(
            select(Resource, City.timezone)
            .join(City, City.id == Resource.city_id)
            .where(
                access,
                Resource.active.is_(True),
                Resource.city_id == user.city_id,
                Resource.dormitory_id.is_(None),
                Resource.faculty_id.is_(None),
                Resource.meeting_capacity >= search.group_size,
            )
            .order_by(Resource.meeting_capacity, Resource.id)
            .limit(limit + 1)
        )
    ).all()
    now = clock.now()
    candidates: list[MeetingOption] = []
    for resource, timezone in rooms[:limit]:
        zone = ZoneInfo(timezone)
        try:
            day = search.local_day(now, zone)
        except OverflowError:
            continue
        if day < now.astimezone(zone).date():
            continue
        count = search.slot_count(resource)
        if not 0 < count <= resource.consecutive_limit:
            continue
        grid = await resource_slot_grid(
            request, session, principal, resource, zone, day
        )
        existing = await user_booked_slots(session, resource.id, principal.user_id)
        suitable = []
        for option, slots in meeting_candidates(grid, resource, search, zone, count):
            try:
                check_limits(resource, zone, slots, existing)
            except ProblemError as exc:
                if exc.problem_type is not LIMIT:
                    raise
                continue
            suitable.append(option)
            if len(suitable) == MEETING_OPTION_LIMIT:
                break
        candidates.extend(suitable)

    candidates.sort(
        key=lambda option: (
            option.starts_at,
            option.meeting_capacity,
            option.resource_id,
        )
    )
    return MeetingOptions(
        items=candidates[:MEETING_OPTION_LIMIT], truncated=len(rooms) > limit
    )


def meeting_candidates(
    grid: SlotGrid,
    resource: Resource,
    search: MeetingSearch,
    zone: ZoneInfo,
    count: int,
) -> Iterable[tuple[MeetingOption, list[Slot]]]:
    assert resource.meeting_capacity is not None  # noqa: S101 - SQL eligibility
    for index, slot in enumerate(grid.slots):
        available = grid.slots[index : index + count]
        if len(available) != count or not all(item.available for item in available):
            continue
        selection = [Slot(item.starts_at, item.ends_at) for item in available]
        if not all(
            left.ends_at == right.starts_at for left, right in pairwise(selection)
        ) or not search.within(selection, zone):
            continue
        yield (
            MeetingOption(
                resource_id=resource.id,
                resource_name=grid.resource.name,
                timezone=zone.key,
                meeting_capacity=resource.meeting_capacity,
                group_size=search.group_size,
                resource_version=resource.version,
                starts_at=slot.starts_at,
                ends_at=selection[-1].ends_at,
                slot_count=count,
            ),
            selection,
        )


@router.get("/resources/{resource_id}")
async def get_booking_resource(
    resource_id: UUID, request: Request, session: DbSession, principal: CurrentUser
) -> ResourceSummary:
    """Read a visible active resource and the campus time zone used for booking."""
    resource, zone = await member_resource(session, resource_id, principal)
    return summary(resource, zone, request)


def resource_validation(request: Request, pointer: str, message: str) -> ProblemError:
    return ProblemError(
        VALIDATION_FAILED,
        errors=[
            FieldError(
                code="value_error",
                pointer=f"#/{pointer}",
                detail=translate(message, request_locale(request)),
            )
        ],
    )


def validate_schedule(request: Request, body: ResourceInput) -> None:
    if body.dormitory_id is not None and body.faculty_id is not None:
        raise resource_validation(request, "faculty_id", N_("Choose at most one area."))
    if body.consecutive_limit > body.daily_limit:
        raise resource_validation(
            request,
            "consecutive_limit",
            N_("The consecutive limit cannot exceed the daily limit."),
        )
    previous = None
    for index, window in sorted(
        enumerate(body.hours), key=lambda item: (item[1].weekday, item[1].opens)
    ):
        if window.closes - window.opens < body.slot_minutes:
            raise resource_validation(
                request,
                f"hours/{index}/closes",
                N_("An opening window must fit at least one slot."),
            )
        if (
            previous
            and previous.weekday == window.weekday
            and previous.closes > window.opens
        ):
            raise resource_validation(
                request, f"hours/{index}/opens", N_("Opening windows cannot overlap.")
            )
        previous = window


def require_management(
    permissions: PermissionContext, dormitory_id: UUID | None, faculty_id: UUID | None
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


async def validate_area(session: AsyncSession, body: ResourceSchedule) -> None:
    if await session.get(City, body.city_id) is None:
        raise ProblemError(NOT_FOUND)
    for model, area_id in (
        (Dormitory, body.dormitory_id),
        (Faculty, body.faculty_id),
    ):
        if area_id is not None and not await session.scalar(
            select(model.id).where(model.id == area_id, model.city_id == body.city_id)
        ):
            raise ProblemError(NOT_FOUND)


async def audit_resource(
    session: AsyncSession, resource: Resource, action: str, actor_id: UUID | None
) -> None:
    await record_action(
        session,
        actor_id=actor_id,
        action=f"booking.resource.{action}",
        object_type="resource",
        object_id=resource.id,
    )


@router.post("/resources", status_code=201)
async def create_booking_resource(
    request: Request, body: ResourceInput, session: DbSession, permissions: Permissions
) -> ResourceDetails:
    """Create a resource in the caller's management scope."""
    require_management(permissions, body.dormitory_id, body.faculty_id)
    validate_schedule(request, body)
    await validate_area(session, body)
    resource = Resource(**body.model_dump(), version=1)
    session.add(resource)
    await session.flush()
    await audit_resource(session, resource, "create", permissions.user_id)
    return ResourceDetails.model_validate(resource)


async def commitments_end(session: AsyncSession, resource_id: UUID) -> datetime | None:
    now = clock.now()
    booked = await session.scalar(
        select(func.max(Booking.ends_at)).where(
            Booking.resource_id == resource_id,
            Booking.cancelled_at.is_(None),
            Booking.ends_at > now,
        )
    )
    queued = await session.scalar(
        select(func.max(SlotQueueEntry.starts_at)).where(
            SlotQueueEntry.resource_id == resource_id,
            SlotQueueEntry.status.in_(ACTIVE_QUEUE),
            SlotQueueEntry.starts_at > now,
        )
    )
    return max((end for end in (booked, queued) if end is not None), default=None)


async def schedule_resource_change(
    session: AsyncSession, resource: Resource, change: DeferredChange
) -> None:
    resource.pending_change = change.model_dump(mode="json")
    # Use independent jobs so replacing a draft never waits for a job already
    # claimed by the scheduler, which will check the token under the row lock.
    await schedule_deadline(
        session,
        APPLY_RESOURCE_CHANGE,
        change.effective_at,
        {"resource_id": str(resource.id), "token": str(change.token)},
    )


@deadline_handlers.register(APPLY_RESOURCE_CHANGE)
async def apply_resource_change(session: AsyncSession, job: JobInfo) -> None:
    resource, _zone = await resource_and_zone(
        session, UUID(job.payload["resource_id"]), lock=True
    )
    if resource.pending_change is None:
        return
    change = DeferredChange.model_validate(resource.pending_change)
    if str(change.token) != job.payload["token"]:
        return
    settings = change.settings
    actor = await session.get(User, change.actor_id)
    roles = await user_roles(session, change.actor_id) if actor is not None else ()
    permissions = PermissionContext(
        change.actor_id, actor.account_type if actor else "", roles
    )
    try:
        require_management(permissions, resource.dormitory_id, resource.faculty_id)
        require_management(permissions, settings.dormitory_id, settings.faculty_id)
        await validate_area(session, settings)
    except ProblemError:
        action = "discard_change"
    else:
        ends_at = await commitments_end(session, resource.id)
        if ends_at is not None:
            change.effective_at = ends_at
            await schedule_resource_change(session, resource, change)
            return
        for key, value in settings.model_dump().items():
            setattr(resource, key, value)
        action = "apply_change"
    resource.pending_change = None
    resource.version += 1
    await audit_resource(
        session, resource, action, actor.id if actor is not None else None
    )


@router.put("/resources/{resource_id}")
async def update_booking_resource(  # noqa: PLR0913, PLR0917 - request inputs
    resource_id: UUID,
    request: Request,
    body: ResourceInput,
    session: DbSession,
    permissions: Permissions,
    version: Annotated[int | None, Query(ge=1)] = None,
    defer: Annotated[
        bool, Query(description="Save blocked schedule edits for later.")
    ] = False,
) -> ResourceDetails:
    """Replace resource settings or archive it while preserving existing bookings."""
    permissions.require_role(Role.HEADMAN, Role.ADMINISTRATOR)
    resource, _zone = await resource_and_zone(session, resource_id, lock=True)
    require_management(permissions, resource.dormitory_id, resource.faculty_id)
    require_management(permissions, body.dormitory_id, body.faculty_id)
    if version is not None and resource.version != version:
        raise ProblemError(RESOURCE_STALE, current_version=resource.version)
    validate_schedule(request, body)
    await validate_area(session, body)
    values = body.model_dump()
    # Preserve optional metadata when older clients replace the schedule.
    for field in ("description", "meeting_capacity"):
        if field not in body.model_fields_set:
            values.pop(field)
    changes = {
        key: value for key, value in values.items() if getattr(resource, key) != value
    }
    schedule_fields = ResourceSchedule.model_fields.keys()
    schedule_changed = not schedule_fields.isdisjoint(changes)
    pending = None
    if schedule_changed:
        ends_at = await commitments_end(session, resource.id)
        if ends_at is not None:
            if not defer:
                raise ProblemError(RESOURCE_IN_USE, available_at=ends_at)
            pending = DeferredChange(
                token=uuid4(),
                actor_id=permissions.user_id,
                effective_at=ends_at,
                settings=ResourceSchedule.model_validate(values),
            )
            for key in schedule_fields & changes.keys():
                del changes[key]
    cancel_pending = resource.pending_change is not None and (
        schedule_changed or defer or changes.get("active") is False
    )
    if pending is not None:
        await schedule_resource_change(session, resource, pending)
    elif cancel_pending:
        resource.pending_change = None
    for key, value in changes.items():
        setattr(resource, key, value)
    if changes or pending is not None or cancel_pending:
        resource.version += 1
        if not resource.active:
            await queue.archive_queue(session, resource)
        action = "defer_change" if pending else "update"
        await audit_resource(session, resource, action, permissions.user_id)
    return ResourceDetails.model_validate(resource)


def describe_slot(  # noqa: PLR0913, PLR0917 - slot projection context
    slot: Slot,
    occupied: Sequence[Row[BookedSlot, UUID]],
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
    resource, zone = await member_resource(session, resource_id, principal)
    grid = await resource_slot_grid(request, session, principal, resource, zone, day)
    if available_only:
        grid.slots = [slot for slot in grid.slots if slot.available]
    return grid


async def resource_slot_grid(  # noqa: PLR0913, PLR0917 - slot query context
    request: Request,
    session: DbSession,
    principal: CurrentUser,
    resource: Resource,
    zone: ZoneInfo,
    day: date | None,
) -> SlotGrid:
    now = clock.now()
    day = day or now.astimezone(zone).date()
    try:
        slots = slots_for_day(resource.hours, resource.slot_minutes, zone, day)
    except OverflowError as exc:
        raise ProblemError(INVALID_SLOT) from exc
    result: list[ResourceSlot] = []
    if slots:
        occupied = (
            await session.execute(
                select(BookedSlot, Booking.user_id)
                .join(Booking, Booking.id == BookedSlot.booking_id)
                .where(
                    *occupied_slots(resource.id, slots[0].starts_at, slots[-1].ends_at)
                )
            )
        ).all()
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
        slots=result,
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
    resource, zone = await member_resource(session, resource_id, principal, lock=True)
    if body.meeting_size is not None:
        user = await session.get(User, principal.user_id)
        if user is None or not shared_room(resource, user.city_id, body.meeting_size):
            raise ProblemError(MEETING_ROOM_UNAVAILABLE)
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
        owned_bookings(principal.user_id).order_by(
            Booking.starts_at.desc(), Booking.id.desc()
        )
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
    # A stale assistant proposal must not claim it cancelled a booking
    # already cancelled elsewhere. Ordinary manual cancellation stays idempotent.
    if (
        member_action_actor.get() == principal.user_id
        and booking.cancelled_at is not None
    ):
        raise ProblemError(BOOKING_ALREADY_CANCELLED)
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
    resource, zone = await member_resource(session, resource_id, principal, lock=True)
    (slot,) = select_slots(resource, zone, body.starts_at, 1)
    entry = await queue.join(
        session, resource, principal.user_id, slot.starts_at, request.app.state.settings
    )
    entries = await queue.active_entries(session, resource.id, slot.starts_at)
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
    resource, zone = await member_resource(session, resource_id, principal, lock=True)
    (slot,) = select_slots(resource, zone, body.starts_at, 1)
    timing = queue.offer_timing(request.app.state.settings)
    entries = await queue.active_entries(session, resource.id, slot.starts_at)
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
