"""Event publication, condition changes and atomic signup."""

from typing import Literal
from uuid import UUID

from fastapi import Request
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import or_, select
from sqlalchemy.orm import raiseload

from campus.core import clock
from campus.core.config import Settings
from campus.core.web import DbSession, ProblemError
from campus.core.web.datetimes import Instant
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import (
    ProfiledUser,
    User,
    contact_block_exists,
    lock_affiliation_user,
    serialize_contact_pair,
)
from campus.modules.listings.api import (
    InteractionOutput,
    ItemInput,
    ListingOutput,
    TrustThresholdInput,
    check_category,
    check_expected_publish_area,
    check_participant,
    check_publish_access,
    expiry_deadline,
    publication_quota,
    router,
)
from campus.modules.listings.models import (
    RIDE_KIND,
    SIGNUP_KINDS,
    AttendanceMode,
    Interaction,
    InteractionStatus,
    Listing,
    ListingStatus,
    Ride,
    Visibility,
    WaitlistEntry,
    WaitlistStatus,
)
from campus.modules.listings.service import (
    AREA_KINDS,
    CONFLICT,
    EVENT_CAPACITY_CONFLICT,
    EVENT_CONDITIONS_CHANGED,
    FORBIDDEN,
    STALE,
    ListingAccess,
    active_waitlist,
    append_waitlist_entry,
    claim_offer,
    event_offers,
    expire_offer,
    join_waitlist,
    listing_access,
    locked,
    mark_conditions_changed,
    offer_next,
    record,
    record_waitlist,
    register_event,
    release_event_offers,
    require_live,
    require_trust_threshold,
    schedule_event_open,
    schedule_meeting_reminders,
    validate_event,
    validate_place,
    visible,
)
from campus.modules.notifications import notify
from campus.modules.publications import require_club_editor
from campus.modules.university import City

__all__ = ["router"]


class ScheduledSignupInput(ItemInput):
    club_page_id: UUID | None = None
    starts_at: Instant
    location: str
    capacity: int = Field(ge=1)
    draft: Literal[False] = False
    expected_area_id: UUID | None = None
    photo_ids: list[UUID] = Field(default_factory=list)


class EventInput(ScheduledSignupInput):
    ends_at: Instant


class RideInput(ScheduledSignupInput):
    """Publish a ride with its departure time, place and available seats."""

    destination: str


class ScheduledSignupEdit(TrustThresholdInput):
    model_config = ConfigDict(extra="forbid")
    version: int = Field(ge=1)
    starts_at: Instant
    location: str
    capacity: int = Field(ge=1)


class EventEdit(ScheduledSignupEdit):
    ends_at: Instant


class RideEdit(ScheduledSignupEdit):
    destination: str


class SignupInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    join_queue: bool = False


class SignupOutput(BaseModel):
    result: Literal["registered", "queued", "full"]
    interaction: InteractionOutput | None = None
    remaining_places: int


@router.post("/events", status_code=201)
async def publish_event(
    data: EventInput, request: Request, session: DbSession, principal: ProfiledUser
) -> ListingOutput:
    return await publish_scheduled_listing(
        data, session, principal, request.app.state.settings
    )


@router.post("/rides", status_code=201)
async def publish_ride(
    data: RideInput, request: Request, session: DbSession, principal: ProfiledUser
) -> ListingOutput:
    return await publish_scheduled_listing(
        data, session, principal, request.app.state.settings
    )


async def publish_scheduled_listing(
    data: EventInput | RideInput,
    session: DbSession,
    principal: ProfiledUser,
    settings: Settings,
) -> ListingOutput:
    if isinstance(data, RideInput):
        kind = RIDE_KIND
        ride = Ride(destination=validate_place(data.destination, settings))
        ends_at = data.starts_at + settings.ride_attendance_margin
    else:
        kind = "event"
        ride = None
        ends_at = data.ends_at
    location = validate_event(data.starts_at, ends_at, data.location, settings)
    user = await lock_affiliation_user(session, principal.user_id)
    await check_publish_access(session, user, data.visibility, data.audience)
    check_expected_publish_area(user, data.visibility, data.expected_area_id)
    await check_category(session, data.category_id)
    if data.club_page_id is not None:
        await require_club_editor(session, data.club_page_id, principal.user_id)
    await publication_quota(session, user.id, settings)
    assert user.city_id is not None  # noqa: S101 - ProfiledUser
    listing = Listing(
        author=user,
        author_id=user.id,
        author_dormitory_id=user.dormitory_id,
        kind=kind,
        ride=ride,
        title=data.title,
        description=data.description,
        visibility=data.visibility,
        audience=data.audience,
        city_id=user.city_id,
        city=await session.get(City, user.city_id),
        faculty_id=user.faculty_id if data.visibility == Visibility.FACULTY else None,
        dormitory_id=user.dormitory_id
        if data.visibility == Visibility.DORMITORY
        else None,
        status=ListingStatus.ACTIVE,
        category_id=data.category_id,
        club_page_id=data.club_page_id,
        expires_at=ends_at,
        event_starts_at=data.starts_at,
        event_ends_at=ends_at,
        event_location=location,
        event_capacity=data.capacity,
        event_registered=0,
        event_attendance_mode=AttendanceMode.SELF,
    )
    data.apply_trust_threshold(listing)
    session.add(listing)
    await session.flush()
    if data.photo_ids:
        # The files module also reads listings for its existing photo endpoints.
        from campus.modules.files import replace_listing_photos  # noqa: PLC0415

        await replace_listing_photos(
            session, listing, user.id, data.photo_ids, settings
        )
    record(session, listing, user.id, "published", None)
    await expiry_deadline(session, listing)
    await schedule_event_open(session, listing, settings)
    return ListingOutput.model_validate(listing)


async def _lock_signup(
    session: DbSession, listing_id: UUID, user_id: UUID
) -> tuple[Listing, User, bool]:
    """Read signup state *after* locking the listing and the contact pair.

    A SELECT FOR UPDATE can wait for a winner and still use the snapshot
    from before that winner committed in its subqueries. Keep the checks
    in a separate statement, with one fresh snapshot for all of them.
    """
    listing = await session.scalar(
        select(Listing)
        .options(raiseload("*"))
        .where(Listing.id == listing_id)
        .with_for_update(of=Listing)
    )
    if listing is None:
        raise ProblemError(NOT_FOUND)
    await serialize_contact_pair(session, user_id, listing.author_id)
    interaction = select(Interaction.id).where(
        Interaction.listing_id == listing.id,
        Interaction.participant_id == user_id,
        Interaction.status.in_((InteractionStatus.PENDING, InteractionStatus.ACCEPTED)),
    )
    queue = select(WaitlistEntry.id).where(
        WaitlistEntry.listing_id == listing.id,
        WaitlistEntry.status.in_((WaitlistStatus.WAITING, WaitlistStatus.OFFERED)),
    )
    # With no free seats, other users' waiting entries cannot be promoted.
    # Outstanding offers must still be reconciled, including expired ones.
    if not listing.remaining_places:
        queue = queue.where(
            or_(
                WaitlistEntry.participant_id == user_id,
                WaitlistEntry.status == WaitlistStatus.OFFERED,
            )
        )
    user, blocked, reconcile = (
        await session.execute(
            select(
                User,
                contact_block_exists(user_id, listing.author_id),
                or_(interaction.exists(), queue.exists()),
            ).where(User.id == user_id)
        )
    ).one()
    check_participant(listing, user)
    if blocked:
        raise ProblemError(NOT_FOUND)
    access = (
        await listing_access(session, user, member_only=True)
        if listing.visibility in AREA_KINDS
        else ListingAccess({}, False)
    )
    if not await visible(session, listing, user, access, read_only=False):
        raise ProblemError(NOT_FOUND)
    return listing, user, reconcile


async def _refresh_event_offers(
    session: DbSession, listing: Listing, settings: Settings
) -> list[WaitlistEntry]:
    if listing.event_starts_at is None:
        raise ProblemError(CONFLICT)
    # Catch up under the same aggregate lock if the scheduler has not yet
    # processed an expired offer. Signup still returns one of its three results.
    for offered in await event_offers(session, listing):
        if (
            offered.status == WaitlistStatus.OFFERED
            and offered.offer_expires_at is not None
            and offered.offer_expires_at <= clock.now()
        ):
            await expire_offer(
                session,
                listing,
                offered,
                offer_timeout=settings.listing_offer_timeout,
                open_all_before=settings.listing_open_to_all_before,
            )
    if (
        listing.event_starts_at - clock.now() > settings.listing_open_to_all_before
        or await event_offers(session, listing)
    ):
        await offer_next(
            session,
            listing,
            offer_timeout=settings.listing_offer_timeout,
            open_all_before=settings.listing_open_to_all_before,
        )
    return await event_offers(session, listing)


@router.post("/{listing_id}/signup")
async def signup_event(
    listing_id: UUID,
    data: SignupInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> SignupOutput:
    listing, user, reconcile = await _lock_signup(
        session, listing_id, principal.user_id
    )
    require_live(listing)
    if (
        listing.kind not in SIGNUP_KINDS
        or listing.event_starts_at is None
        or listing.event_starts_at <= clock.now()
    ):
        raise ProblemError(CONFLICT)
    settings: Settings = request.app.state.settings
    if reconcile:
        existing = await session.scalar(
            select(Interaction).where(
                Interaction.listing_id == listing.id,
                Interaction.participant_id == user.id,
                Interaction.status == InteractionStatus.ACCEPTED,
            )
        )
        if existing is not None:
            return SignupOutput(
                result="registered",
                interaction=InteractionOutput.model_validate(existing),
                remaining_places=listing.remaining_places or 0,
            )
        offers = await _refresh_event_offers(session, listing, settings)
        entry = await active_waitlist(session, listing.id, user.id)
    else:
        offers = []
        entry = None
    if entry is not None and entry.status == WaitlistStatus.OFFERED:
        interaction = await claim_offer(session, listing, user, settings, entry=entry)
    elif (listing.remaining_places or 0) > len(offers):
        interaction = await register_event(session, listing, user, settings)
        if entry is not None:
            entry.status = WaitlistStatus.CLAIMED
            entry.interaction_id = interaction.id
            record_waitlist(
                session, listing, user.id, "offer_accepted", entry, "waiting"
            )
    else:
        await require_trust_threshold(session, listing, user.id)
        if data.join_queue and entry is None:
            if reconcile:
                entry = await join_waitlist(session, listing, user)
            else:
                # Participation, queue and capacity were checked together
                # under the listing lock. Only the clock can have advanced.
                if listing.event_starts_at <= clock.now():
                    raise ProblemError(CONFLICT)
                entry = await append_waitlist_entry(session, listing, user)
        return SignupOutput(
            result="queued" if entry else "full",
            remaining_places=listing.remaining_places or 0,
        )
    await session.flush()
    return SignupOutput(
        result="registered",
        interaction=InteractionOutput.model_validate(interaction),
        remaining_places=listing.remaining_places or 0,
    )


@router.patch("/{listing_id}/event")
async def edit_event(
    listing_id: UUID,
    data: EventEdit,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> ListingOutput:
    return await edit_scheduled_listing(
        listing_id, data, session, principal, request.app.state.settings
    )


@router.patch("/{listing_id}/ride")
async def edit_ride(
    listing_id: UUID,
    data: RideEdit,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> ListingOutput:
    return await edit_scheduled_listing(
        listing_id, data, session, principal, request.app.state.settings
    )


async def edit_scheduled_listing(
    listing_id: UUID,
    data: EventEdit | RideEdit,
    session: DbSession,
    principal: ProfiledUser,
    settings: Settings,
) -> ListingOutput:
    listing = await locked(session, listing_id)
    if listing.author_id != principal.user_id:
        raise ProblemError(FORBIDDEN)
    ride_edit = isinstance(data, RideEdit)
    if listing.kind != (RIDE_KIND if ride_edit else "event") or (
        ride_edit
        and (listing.event_starts_at is None or listing.event_starts_at <= clock.now())
    ):
        raise ProblemError(CONFLICT)
    require_live(listing)
    if listing.version != data.version:
        raise ProblemError(STALE, version=listing.version)
    if isinstance(data, RideEdit):
        ends_at = data.starts_at + settings.ride_attendance_margin
        destination = validate_place(data.destination, settings)
    else:
        ends_at = data.ends_at
        destination = None
    location = validate_event(data.starts_at, ends_at, data.location, settings)
    if data.capacity < listing.event_registered:
        raise ProblemError(EVENT_CAPACITY_CONFLICT)
    changed = (
        listing.event_starts_at,
        listing.event_ends_at,
        listing.event_location,
        listing.ride_destination,
    ) != (data.starts_at, ends_at, location, destination)
    if listing.ride is not None:
        listing.ride.destination = destination
    # Replace all pending offers using the new capacity and start time.
    await release_event_offers(session, listing)
    listing.event_starts_at, listing.event_ends_at = data.starts_at, ends_at
    listing.event_location, listing.event_capacity = location, data.capacity
    listing.expires_at = ends_at
    data.apply_trust_threshold(listing)
    listing.version += 1
    participants = list(
        await session.scalars(
            select(Interaction).where(
                Interaction.listing_id == listing.id,
                Interaction.status == InteractionStatus.ACCEPTED,
            )
        )
    )
    if changed:
        record(
            session, listing, principal.user_id, "conditions_changed", listing.status
        )
        recipients = {item.participant_id for item in participants}
        recipients.update(
            await session.scalars(
                select(WaitlistEntry.participant_id).where(
                    WaitlistEntry.listing_id == listing.id,
                    WaitlistEntry.status.in_(("waiting", "offered")),
                )
            )
        )
        if recipients:
            notify(
                session,
                recipients,
                "listing.event.conditions_changed",
                {
                    "listing_id": str(listing.id),
                    "starts_at": data.starts_at.isoformat(),
                    "ends_at": ends_at.isoformat(),
                    "location": location,
                    **({"destination": destination} if ride_edit else {}),
                },
                message=EVENT_CONDITIONS_CHANGED,
            )
        for interaction in participants:
            mark_conditions_changed(interaction, principal.user_id)
            meeting = interaction.meeting
            if meeting is not None:
                meeting.scheduled_at, meeting.location = data.starts_at, location
                meeting.version += 1
                await schedule_meeting_reminders(
                    session, settings, listing, interaction, meeting
                )
    else:
        record(session, listing, principal.user_id, "edited", listing.status)
    await expiry_deadline(session, listing)
    await schedule_event_open(session, listing, settings)
    await offer_next(
        session,
        listing,
        offer_timeout=settings.listing_offer_timeout,
        open_all_before=settings.listing_open_to_all_before,
    )
    await session.flush()
    return ListingOutput.model_validate(listing)
