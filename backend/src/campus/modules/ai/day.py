"""An owner-only day projection, with no access to chats or external calendars."""

from dataclasses import dataclass
from datetime import UTC, date, datetime, time, timedelta
from uuid import UUID
from zoneinfo import ZoneInfo

from pydantic import AwareDatetime, BaseModel
from sqlalchemy import and_, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Locale
from campus.modules.booking import calendar_bookings
from campus.modules.identity import User
from campus.modules.university import City

_DAY_OFFSETS = {"yesterday": -1, "today": 0, "tomorrow": 1}


def _day_bounds(value: str, zone: ZoneInfo) -> tuple[date, datetime, datetime]:
    try:
        if value in _DAY_OFFSETS:
            day = clock.now().astimezone(zone).date() + timedelta(
                days=_DAY_OFFSETS[value]
            )
        else:
            day = date.fromisoformat(value)
            if value != day.isoformat():
                raise ValueError
        start = datetime.combine(day, time.min, zone).astimezone(UTC)
        end = datetime.combine(day + timedelta(days=1), time.min, zone).astimezone(UTC)
    except OverflowError, ValueError:
        raise ValueError("Invalid campus day") from None
    return day, start, end


class CampusDayItem(BaseModel):
    kind: str
    title: str
    status: str
    starts_at: AwareDatetime
    ends_at: AwareDatetime | None = None
    listing_id: UUID | None = None


class CampusDay(BaseModel):
    day: date
    timezone: str
    items: list[CampusDayItem]


@dataclass(frozen=True, slots=True)
class DayItem:
    id: UUID
    kind: str
    title: str
    status: str
    starts_at: datetime
    ends_at: datetime | None = None
    listing_id: UUID | None = None

    def project(self, zone: ZoneInfo) -> CampusDayItem:
        return CampusDayItem(
            kind=self.kind,
            title=self.title,
            status=self.status,
            starts_at=self.starts_at.astimezone(zone),
            ends_at=self.ends_at.astimezone(zone) if self.ends_at else None,
            listing_id=self.listing_id,
        )


async def _listing_items(
    session: AsyncSession, user_id: UUID, start: datetime, end: datetime
) -> list[DayItem]:
    """Only dated rows for a current participation, hosted event or lesson."""
    from campus.modules.listings import (  # noqa: PLC0415 - listing API cycle
        RIDE_KIND,
        SIGNUP_KINDS,
        Interaction,
        InteractionStatus,
        Listing,
        ListingStatus,
        Meeting,
    )

    active = (InteractionStatus.ACCEPTED, InteractionStatus.COMPLETED)
    event = Listing.kind.in_(SIGNUP_KINDS)
    # A ride's stored end closes QR attendance, not the journey.
    in_day = and_(
        Listing.event_starts_at < end,
        or_(
            Listing.event_starts_at >= start,
            and_(Listing.kind != RIDE_KIND, Listing.event_ends_at > start),
        ),
    )
    schedule = and_(Meeting.scheduled_at >= start, Meeting.scheduled_at < end)
    due = and_(
        Interaction.status == InteractionStatus.ACCEPTED,
        Interaction.return_due_at >= start,
        Interaction.return_due_at < end,
    )
    host = Listing.author_id == user_id
    rows = await session.execute(
        select(
            Listing.id,
            Listing.kind,
            Listing.title,
            host.label("is_host"),
            Listing.event_starts_at,
            Listing.event_ends_at,
            Interaction.id.label("participation_id"),
            Interaction.status,
            Meeting.scheduled_at,
            Interaction.return_due_at,
        )
        .outerjoin(
            Interaction,
            and_(
                Interaction.listing_id == Listing.id,
                or_(
                    Interaction.participant_id == user_id,
                    and_(Listing.kind == "skill", host),
                ),
                Interaction.status.in_(active),
            ),
        )
        .outerjoin(Meeting, Meeting.interaction_id == Interaction.id)
        .where(
            Listing.purged_at.is_(None),
            Listing.status.in_(
                (ListingStatus.ACTIVE, ListingStatus.BUSY, ListingStatus.COMPLETED)
            ),
            or_(
                and_(event, in_day, or_(host, Interaction.id.is_not(None))),
                and_(~event, or_(schedule, due)),
            ),
        )
        .order_by(Interaction.id.desc().nulls_last())
    )
    items: list[DayItem] = []
    events: set[UUID] = set()
    for row in rows:
        if row.kind in SIGNUP_KINDS:
            if row.id not in events and row.event_starts_at is not None:
                events.add(row.id)
                items.append(
                    DayItem(
                        row.id,
                        "hosted_event" if row.is_host else row.kind,
                        row.title,
                        row.status or "hosting",
                        row.event_starts_at,
                        None if row.kind == RIDE_KIND else row.event_ends_at,
                        row.id,
                    )
                )
            continue
        if row.scheduled_at is not None and start <= row.scheduled_at < end:
            items.append(
                DayItem(
                    row.participation_id,
                    "scheduled_meeting",
                    row.title,
                    row.status,
                    row.scheduled_at,
                    listing_id=row.id,
                )
            )
        if (
            row.status == InteractionStatus.ACCEPTED
            and row.return_due_at is not None
            and start <= row.return_due_at < end
        ):
            items.append(
                DayItem(
                    row.participation_id,
                    "return_due",
                    row.title,
                    row.status,
                    row.return_due_at,
                    listing_id=row.id,
                )
            )
    return items


async def campus_day(
    session: AsyncSession, user_id: UUID, value: str, locale: Locale, fallback: str
) -> CampusDay:
    zone_key = await session.scalar(
        select(City.timezone)
        .join(User, User.city_id == City.id)
        .where(User.id == user_id)
    )
    zone = ZoneInfo(zone_key or fallback)
    day, start, end = _day_bounds(value, zone)
    items = await _listing_items(session, user_id, start, end)
    bookings = await calendar_bookings(
        session,
        user_id,
        locale,
        active_during=(start, end),
    )
    items.extend(
        DayItem(
            row.id,
            "resource_booking",
            row.resource_name,
            "confirmed",
            row.starts_at,
            row.ends_at,
        )
        for row in bookings
    )
    items.sort(key=lambda row: (row.starts_at, row.kind, row.id))
    return CampusDay(
        day=day, timezone=zone.key, items=[row.project(zone) for row in items]
    )
