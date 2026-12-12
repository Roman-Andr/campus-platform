"""FIFO per individual slot, with transactional deadlines and notifications."""

from collections.abc import Iterable
from datetime import datetime, timedelta
from uuid import UUID

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Settings
from campus.core.deadlines import deadline_handlers, schedule_deadline
from campus.core.i18n import N_
from campus.core.jobs import JobInfo
from campus.core.web.problems import ProblemError, ProblemType
from campus.modules.booking.models import (
    ACTIVE_QUEUE,
    BookedSlot,
    Booking,
    QueueEvent,
    QueueStatus,
    Resource,
    SlotQueueEntry,
)
from campus.modules.booking.service import (
    has_occupied_slot,
    occupied_slots,
    require_bookable,
    resource_and_zone,
)
from campus.modules.notifications import (
    LISTING_OFFER,
    LISTING_OFFER_EXPIRED,
    LISTING_WAITLIST_OPEN,
    notify,
)

DUPLICATE = ProblemType(
    "booking_queue_duplicate", 409, N_("You are already in this slot's waitlist.")
)
FREE = ProblemType(
    "booking_queue_free", 409, N_("The slot is free. You can book it now.")
)
MISSING = ProblemType(
    "booking_queue_missing", 409, N_("This waitlist entry is no longer active.")
)
NO_OFFER = ProblemType(
    "booking_offer_missing", 409, N_("There is no current offer for this slot.")
)
OWN_SLOT = ProblemType(
    "booking_queue_own_slot", 409, N_("You already have a booking for this slot.")
)
REMOVED = N_("The resource was archived and the slot waitlist closed.")
QUEUE_DUE = "booking.queue_due"


def transition(
    session: AsyncSession, entry: SlotQueueEntry, status: QueueStatus
) -> None:
    entry.status = status
    session.add(QueueEvent(entry_id=entry.id, status=status))


def remove_entries(
    session: AsyncSession, entries: Iterable[SlotQueueEntry]
) -> set[UUID]:
    recipients = set()
    for entry in entries:
        transition(session, entry, QueueStatus.REMOVED)
        recipients.add(entry.user_id)
    return recipients


async def active_entries(
    session: AsyncSession,
    resource_id: UUID,
    start: datetime,
    end: datetime | None = None,
) -> list[SlotQueueEntry]:
    return list(
        await session.scalars(
            select(SlotQueueEntry)
            .where(
                SlotQueueEntry.resource_id == resource_id,
                SlotQueueEntry.starts_at.between(start, start if end is None else end),
                SlotQueueEntry.status.in_(ACTIVE_QUEUE),
            )
            .order_by(SlotQueueEntry.created_at, SlotQueueEntry.id)
        )
    )


async def due_job(
    session: AsyncSession,
    resource: Resource,
    start: datetime,
    due: datetime,
    timing: tuple[timedelta, timedelta],
) -> None:
    await schedule_deadline(
        session,
        QUEUE_DUE,
        due,
        {
            "resource_id": str(resource.id),
            "start": start.isoformat(),
            "timeout": timing[0].total_seconds(),
            "lead": timing[1].total_seconds(),
        },
    )


async def advance(  # noqa: PLR0911 - queue state exits
    session: AsyncSession,
    resource: Resource,
    start: datetime,
    timing: tuple[timedelta, timedelta],
) -> SlotQueueEntry | None:
    entries = await active_entries(session, resource.id, start)
    if not entries:
        return None
    now = clock.now()
    if not resource.active or start <= now:
        remove_entries(session, entries)
        return None
    params = {"resource_id": str(resource.id), "time": start.isoformat()}
    offered = next(
        (entry for entry in entries if entry.status == QueueStatus.OFFERED), None
    )
    if offered is not None and offered.expires_at is not None:
        if offered.expires_at > now:
            return offered
        transition(session, offered, QueueStatus.EXPIRED)
        notify(
            session, {offered.user_id}, "booking.changed", params, LISTING_OFFER_EXPIRED
        )
        entries.remove(offered)

    end = start + timedelta(minutes=resource.slot_minutes)
    if await has_occupied_slot(session, resource.id, start, end):
        return None
    timeout, lead = timing
    expiry = min(start - lead, now + timeout)
    if expiry <= now:
        if recipients := remove_entries(session, entries):
            notify(
                session,
                recipients,
                "booking.changed",
                params,
                LISTING_WAITLIST_OPEN,
            )
        return None
    for entry in entries:
        try:
            await require_bookable(session, entry.user_id, resource)
        except ProblemError:
            transition(session, entry, QueueStatus.REMOVED)
            continue
        entry.expires_at = expiry
        transition(session, entry, QueueStatus.OFFERED)
        await due_job(session, resource, start, expiry, timing)
        notify(
            session,
            {entry.user_id},
            "booking.offer",
            {
                **params,
                "expires_at": expiry.isoformat(),
            },
            LISTING_OFFER,
        )
        return entry
    return None


def offer_timing(settings: Settings) -> tuple[timedelta, timedelta]:
    return settings.listing_offer_timeout, settings.listing_open_to_all_before


async def join(
    session: AsyncSession,
    resource: Resource,
    user_id: UUID,
    start: datetime,
    settings: Settings,
) -> SlotQueueEntry:
    timing = offer_timing(settings)
    offered = await advance(session, resource, start, timing)
    entries = await active_entries(session, resource.id, start)
    if any(entry.user_id == user_id for entry in entries):
        raise ProblemError(DUPLICATE)
    end = start + timedelta(minutes=resource.slot_minutes)
    occupant = await session.scalar(
        select(Booking.user_id)
        .join(
            BookedSlot,
            BookedSlot.booking_id == Booking.id,
        )
        .where(*occupied_slots(resource.id, start, end))
        .limit(1)
    )
    if occupant == user_id:
        raise ProblemError(OWN_SLOT)
    if occupant is None and offered is None:
        raise ProblemError(FREE)
    entry = SlotQueueEntry(
        resource_id=resource.id,
        user_id=user_id,
        starts_at=start,
        status=QueueStatus.WAITING,
    )
    session.add(entry)
    await session.flush()
    transition(session, entry, QueueStatus.WAITING)
    if not entries:
        await due_job(session, resource, start, start, timing)
    return entry


async def archive_queue(session: AsyncSession, resource: Resource) -> None:
    entries = await session.scalars(
        select(SlotQueueEntry).where(
            SlotQueueEntry.resource_id == resource.id,
            SlotQueueEntry.status.in_(ACTIVE_QUEUE),
        )
    )
    if recipients := remove_entries(session, entries):
        notify(
            session,
            recipients,
            "booking.changed",
            {
                "resource_id": str(resource.id),
            },
            REMOVED,
        )


@deadline_handlers.register(QUEUE_DUE)
async def queue_due(session: AsyncSession, job: JobInfo) -> None:
    resource, _zone = await resource_and_zone(
        session, UUID(job.payload["resource_id"]), lock=True
    )
    timing = (
        timedelta(seconds=job.payload["timeout"]),
        timedelta(seconds=job.payload["lead"]),
    )
    await advance(
        session, resource, datetime.fromisoformat(job.payload["start"]), timing
    )
