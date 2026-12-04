"""Personal iCalendar subscriptions and authenticated one-off downloads."""

import hashlib
import secrets
from collections.abc import Iterable
from datetime import UTC, datetime
from typing import Any
from uuid import UUID, uuid4

from fastapi import APIRouter, Request, Response
from icalendar import Calendar, Event, Timezone
from pydantic import BaseModel
from sqlalchemy import delete, func, or_, select, true
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import contains_eager

from campus.core import clock
from campus.core.config import Settings
from campus.core.web import (
    ApiRoute,
    CurrentUser,
    DbSession,
    Problem,
    ProblemError,
    api_router,
    request_locale,
)
from campus.core.web.problems import NOT_FOUND
from campus.modules.booking import CalendarBooking, calendar_bookings
from campus.modules.identity import (
    ProfiledUser,
    User,
    active_block,
    lock_affiliation_user,
)
from campus.modules.listings.api import no_meeting_context, readable, user_for
from campus.modules.listings.models import (
    CalendarFeed,
    Interaction,
    InteractionStatus,
    Listing,
    ListingStatus,
    Meeting,
)

CALENDAR_MEDIA = "text/calendar"
PRIVATE_HEADERS = {
    "Cache-Control": "private, no-store",
    "Referrer-Policy": "no-referrer",
}
TOKEN_BYTES = 32
CALENDAR_RESPONSES: dict[int | str, dict[str, Any]] = {
    200: {"content": {CALENDAR_MEDIA: {"schema": {"type": "string"}}}},
    404: {"model": Problem, "description": "Calendar unavailable."},
}
EXPORTABLE_INTERACTIONS = (
    InteractionStatus.ACCEPTED,
    InteractionStatus.COMPLETED,
    InteractionStatus.NO_SHOW,
    InteractionStatus.CANCELLED,
)


class CalendarSubscriptionRoute(ApiRoute):
    """External calendar readers poll with the credential in the URL."""

    requires_client_headers = False


calendar_router = api_router(tags=["calendar"])
subscription_router = APIRouter(
    tags=["calendar"], route_class=CalendarSubscriptionRoute
)


class CalendarFeedStatus(BaseModel):
    generation: UUID | None


class CalendarFeedLink(BaseModel):
    generation: UUID
    url: str


class CalendarResponse(Response):
    media_type = CALENDAR_MEDIA


def calendar_response(events: Iterable[Event], *, filename: str) -> CalendarResponse:
    calendar = Calendar()
    calendar.add("prodid", "-//Campus//Calendar//EN")
    calendar.add("version", "2.0")
    for entry in events:
        calendar.add_component(entry)
    if not calendar.subcomponents:
        # RFC 5545 requires a component even when there are no appointments.
        calendar.add_component(Timezone.from_tzinfo(UTC, tzid="Etc/UTC"))
    return CalendarResponse(
        calendar.to_ical(),
        headers={
            **PRIVATE_HEADERS,
            "Content-Disposition": f'attachment; filename="{filename}.ics"',
        },
    )


def app_url(request: Request, path: str) -> str:
    settings: Settings = request.app.state.settings
    app = str(settings.calendar_web_app_url or request.base_url).rstrip("/")
    return f"{app}/#{path}"


def card_url(
    request: Request, listing_id: UUID, interaction_id: UUID | None = None
) -> str:
    path = f"/listings/{listing_id}"
    if interaction_id is not None:
        path += f"/interactions/{interaction_id}"
    return app_url(request, path)


def calendar_event(  # noqa: PLR0913 - VEVENT properties
    uid: str,
    summary: str,
    updated_at: datetime,
    sequence: int,
    url: str,
    *,
    cancelled: bool,
) -> Event:
    entry = Event()
    entry.add("uid", uid)
    entry.add("summary", summary)
    entry.add("url", url)
    entry.add("sequence", sequence)
    entry.add("dtstamp", updated_at.astimezone(UTC))
    entry.add("last-modified", updated_at.astimezone(UTC))
    entry.add("status", "CANCELLED" if cancelled else "CONFIRMED")
    return entry


def event_entry(
    request: Request,
    listing: Listing,
    *,
    signup_status: str | None = None,
    signup_updated_at: datetime | None = None,
) -> Event:
    assert listing.event_starts_at is not None  # noqa: S101 - event constraint
    assert listing.event_ends_at is not None  # noqa: S101 - event constraint
    entry = calendar_event(
        f"{listing.id}@campus",
        listing.title,
        max(listing.updated_at, signup_updated_at or listing.updated_at),
        listing.version,
        card_url(request, listing.id),
        cancelled=listing.status == ListingStatus.CANCELLED
        or signup_status == InteractionStatus.CANCELLED,
    )
    entry.add("dtstart", listing.event_starts_at.astimezone(UTC))
    entry.add("dtend", listing.event_ends_at.astimezone(UTC))
    if listing.event_location is not None:
        entry.add("location", listing.event_location)
    return entry


def lesson_entry(request: Request, listing: Listing, interaction: Interaction) -> Event:
    meeting = interaction.meeting
    assert meeting is not None  # noqa: S101 - exportable lesson
    assert meeting.scheduled_at is not None  # noqa: S101 - exportable lesson
    cancelled = interaction.status == InteractionStatus.CANCELLED
    entry = calendar_event(
        f"{interaction.id}@campus",
        listing.title,
        max(listing.updated_at, interaction.updated_at, meeting.updated_at),
        listing.version + meeting.version + int(cancelled),
        card_url(request, listing.id, interaction.id),
        cancelled=cancelled,
    )
    entry.add("dtstart", meeting.scheduled_at.astimezone(UTC))
    if meeting.location is not None:
        entry.add("location", meeting.location)
    return entry


def booking_entry(request: Request, booking: CalendarBooking) -> Event:
    cancelled = booking.cancelled_at is not None
    entry = calendar_event(
        f"booking-{booking.id}@campus",
        booking.resource_name,
        booking.cancelled_at or booking.created_at,
        int(cancelled),
        app_url(request, "/my/resource-bookings"),
        cancelled=cancelled,
    )
    entry.add("dtstart", booking.starts_at.astimezone(UTC))
    entry.add("dtend", booking.ends_at.astimezone(UTC))
    return entry


async def own_events(
    request: Request, session: DbSession, user_id: UUID, cutoff: datetime
) -> list[Event]:
    # Only a confirmed signup has a scheduled meeting. Use the newest signup
    # so withdrawing and rejoining never emits two VEVENTs for the same UID.
    signup = (
        select(Interaction.status, Interaction.updated_at)
        .join(Meeting, Meeting.interaction_id == Interaction.id)
        .where(
            Interaction.listing_id == Listing.id,
            Interaction.participant_id == user_id,
            Interaction.status.in_(EXPORTABLE_INTERACTIONS),
            Meeting.scheduled_at.is_not(None),
        )
        .order_by(Interaction.id.desc())
        .limit(1)
        .correlate(Listing)
        .lateral()
    )
    rows = await session.execute(
        select(Listing, signup.c.status, signup.c.updated_at)
        .outerjoin(signup, true())
        .where(
            Listing.kind == "event",
            Listing.purged_at.is_(None),
            Listing.status.not_in((ListingStatus.DRAFT, ListingStatus.HIDDEN)),
            or_(Listing.author_id == user_id, signup.c.status.is_not(None)),
            or_(
                Listing.status != ListingStatus.CANCELLED,
                func.coalesce(Listing.archived_at, Listing.updated_at) >= cutoff,
            ),
            or_(
                signup.c.status.is_(None),
                signup.c.status != InteractionStatus.CANCELLED,
                signup.c.updated_at >= cutoff,
            ),
        )
        .order_by(Listing.event_starts_at, Listing.id)
    )
    return [
        event_entry(request, listing, signup_status=status, signup_updated_at=updated)
        for listing, status, updated in rows
    ]


async def own_lessons(
    request: Request, session: DbSession, user_id: UUID, cutoff: datetime
) -> list[Event]:
    rows = await session.execute(
        select(Listing, Interaction)
        .join(Interaction, Interaction.listing_id == Listing.id)
        .join(Meeting, Meeting.interaction_id == Interaction.id)
        .options(contains_eager(Interaction.meeting))
        .where(
            Listing.kind == "skill",
            Listing.purged_at.is_(None),
            Listing.status.not_in((ListingStatus.DRAFT, ListingStatus.HIDDEN)),
            or_(Listing.author_id == user_id, Interaction.participant_id == user_id),
            Meeting.scheduled_at.is_not(None),
            Interaction.status.in_(EXPORTABLE_INTERACTIONS),
            or_(
                Interaction.status != InteractionStatus.CANCELLED,
                Interaction.updated_at >= cutoff,
            ),
        )
        .order_by(Meeting.scheduled_at, Interaction.id)
    )
    return [
        lesson_entry(request, listing, interaction) for listing, interaction in rows
    ]


@calendar_router.get("/me/calendar-feed")
async def get_calendar_feed(
    response: Response, session: DbSession, principal: ProfiledUser
) -> CalendarFeedStatus:
    feed = await session.get(CalendarFeed, principal.user_id)
    response.headers.update(PRIVATE_HEADERS)
    return CalendarFeedStatus(generation=feed.generation if feed else None)


@calendar_router.post("/me/calendar-feed")
async def rotate_calendar_feed(
    request: Request, response: Response, session: DbSession, principal: ProfiledUser
) -> CalendarFeedLink:
    token = secrets.token_urlsafe(TOKEN_BYTES)
    generation = uuid4()
    values = {
        "generation": generation,
        "token_digest": hashlib.sha256(token.encode()).digest(),
    }
    await lock_affiliation_user(session, principal.user_id)
    await session.execute(
        insert(CalendarFeed)
        .values(user_id=principal.user_id, **values)
        .on_conflict_do_update(index_elements=[CalendarFeed.user_id], set_=values)
    )
    response.headers.update(PRIVATE_HEADERS)
    return CalendarFeedLink(
        generation=generation,
        url=str(request.url_for("read_calendar_subscription", token=token)),
    )


@calendar_router.delete("/me/calendar-feed", status_code=204)
async def disable_calendar_feed(session: DbSession, principal: ProfiledUser) -> None:
    # Serialize with rotation even if there is no subscription row yet.
    await lock_affiliation_user(session, principal.user_id)
    await session.execute(
        delete(CalendarFeed).where(CalendarFeed.user_id == principal.user_id)
    )


@subscription_router.get(
    "/calendar/{token}.ics", response_class=Response, responses=CALENDAR_RESPONSES
)
async def read_calendar_subscription(
    token: str, request: Request, session: DbSession
) -> CalendarResponse:
    user_id = await session.scalar(
        select(CalendarFeed.user_id)
        .join(User, User.id == CalendarFeed.user_id)
        .where(
            CalendarFeed.token_digest == hashlib.sha256(token.encode()).digest(),
            User.anonymized_at.is_(None),
            User.deletion_due_at.is_(None),
        )
    )
    if user_id is None or await active_block(session, user_id) is not None:
        raise ProblemError(NOT_FOUND, headers=PRIVATE_HEADERS)
    settings: Settings = request.app.state.settings
    cutoff = clock.now() - settings.calendar_cancellation_retention
    events = await own_events(request, session, user_id, cutoff)
    events.extend(await own_lessons(request, session, user_id, cutoff))
    bookings = await calendar_bookings(
        session, user_id, request_locale(request), cancellation_cutoff=cutoff
    )
    events.extend(booking_entry(request, booking) for booking in bookings)
    return calendar_response(events, filename="campus-calendar")


@calendar_router.get(
    "/me/resource-bookings/{booking_id}.ics",
    response_class=Response,
    responses=CALENDAR_RESPONSES,
)
async def download_calendar_booking(
    booking_id: UUID, request: Request, session: DbSession, principal: CurrentUser
) -> CalendarResponse:
    bookings = await calendar_bookings(
        session, principal.user_id, request_locale(request), booking_id=booking_id
    )
    if not bookings:
        raise ProblemError(NOT_FOUND, headers=PRIVATE_HEADERS)
    return calendar_response(
        [booking_entry(request, bookings[0])], filename="campus-booking"
    )


@calendar_router.get(
    "/events/{listing_id}.ics",
    response_class=Response,
    responses=CALENDAR_RESPONSES,
)
async def download_calendar_event(
    listing_id: UUID, request: Request, session: DbSession, principal: CurrentUser
) -> CalendarResponse:
    user = await user_for(session, principal)
    listing = await readable(
        session, listing_id, user, member_only=principal.member_only
    )
    if (
        listing.kind != "event"
        or listing.purged_at is not None
        or listing.status in (ListingStatus.DRAFT, ListingStatus.HIDDEN)
    ):
        raise ProblemError(NOT_FOUND)
    return calendar_response([event_entry(request, listing)], filename="campus-event")


@calendar_router.get(
    "/listings/{listing_id}/interactions/{interaction_id}.ics",
    response_class=Response,
    responses=CALENDAR_RESPONSES,
)
async def download_calendar_lesson(
    listing_id: UUID,
    interaction_id: UUID,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
) -> CalendarResponse:
    listing, interaction = await no_meeting_context(
        session, listing_id, interaction_id, principal.user_id, lock=False
    )
    if (
        listing.kind != "skill"
        or listing.purged_at is not None
        or listing.status in (ListingStatus.DRAFT, ListingStatus.HIDDEN)
        or interaction.status not in EXPORTABLE_INTERACTIONS
        or interaction.meeting is None
        or interaction.meeting.scheduled_at is None
    ):
        raise ProblemError(NOT_FOUND)
    return calendar_response(
        [lesson_entry(request, listing, interaction)], filename="campus-lesson"
    )
