"""Group purchase publication, share collection and composition fixation."""

from decimal import Decimal
from uuid import UUID

from fastapi import Request, Response
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import select

from campus.core import clock
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.web import DbSession, ProblemError, ProblemType
from campus.core.web.datetimes import Instant
from campus.core.web.problems import NOT_FOUND, ProblemResponse, problem_response
from campus.modules.identity import ProfiledUser, lock_affiliation_user
from campus.modules.listings.api import (
    InteractionOutput,
    ListingOutput,
    TrustThresholdInput,
    attach_applicant_trust,
    check_category,
    check_expected_publish_area,
    check_participant,
    check_publish_access,
    check_text,
    expiry_deadline,
    publication_quota,
    router,
    user_for,
)
from campus.modules.listings.models import (
    Audience,
    Interaction,
    InteractionStatus,
    Listing,
    ListingStatus,
    PurchaseStage,
    Visibility,
)
from campus.modules.listings.service import (
    CONFLICT,
    FORBIDDEN,
    INVALID_CONTENT,
    MEETING_RESCHEDULED,
    MEETING_SCHEDULED,
    PURCHASE_CLOSED,
    PURCHASE_SHARE_EXISTS,
    STALE,
    accepted_interactions,
    append_event,
    assign_purchase_pickup,
    cancel_purchase_withdrawal,
    change_purchase_units,
    decide_purchase_withdrawal,
    ensure_can_respond,
    join_purchase,
    leave_purchase,
    locked,
    mark_conditions_changed,
    normalized_cancellation_reason,
    offer_timing,
    purchase_has_marked_payment,
    record,
    request_purchase_withdrawal,
    require_live,
    schedule_purchase_deadlines,
    update_purchase_conditions,
    validate_meeting,
    validate_purchase,
    visible,
)
from campus.modules.notifications import PURCHASE_CONDITIONS_CHANGED, notify
from campus.modules.university import City

__all__ = ["router"]


class PurchaseInput(TrustThresholdInput):
    """Fields of a group purchase; the amount is always units x price."""

    model_config = ConfigDict(extra="forbid")
    title: str
    description: str
    visibility: Visibility = Visibility.CITY
    audience: Audience = Audience.STUDENTS
    category_id: UUID | None = None
    expected_area_id: UUID | None = None
    unit_label: str | None = None
    price_per_unit: Decimal = Field(gt=0, max_digits=12, decimal_places=2)
    min_units: int = Field(ge=1)
    max_units: int = Field(ge=1)
    collection_deadline: Instant


class PurchaseEdit(BaseModel):
    model_config = ConfigDict(extra="forbid")
    version: int = Field(ge=1)
    price_per_unit: Decimal | None = Field(
        default=None, gt=0, max_digits=12, decimal_places=2
    )
    min_units: int | None = Field(default=None, ge=1)
    max_units: int | None = Field(default=None, ge=1)
    collection_deadline: Instant | None = None


class ActualPurchasePrice(BaseModel):
    model_config = ConfigDict(extra="forbid")

    price_per_unit: Decimal = Field(gt=0, max_digits=12, decimal_places=2)
    reason: str


class PurchasePickupInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    time: Instant
    location: str


ACTUAL_PRICE_REASON_INVALID = ProblemType(
    "listing_purchase_price_reason_invalid",
    422,
    N_("Enter a reason for the price change."),
    N_("The reason must be at most {max} characters."),
)


class ShareInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    units: int = Field(ge=1)


class WithdrawalInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reason: str | None = None


class WithdrawalDecision(BaseModel):
    model_config = ConfigDict(extra="forbid")
    approve: bool
    reason: str | None = Field(default=None, max_length=500)


class PurchaseShareOutput(InteractionOutput):
    """A share with the amount derived from its units and the current price."""

    unit_price: Decimal
    amount: Decimal


class PurchaseComposition(BaseModel):
    """The fixed or collecting composition, visible to the organiser."""

    listing_id: UUID
    stage: PurchaseStage
    pickup_at: Instant | None = None
    pickup_location: str | None = None
    unit_price: Decimal
    min_units: int
    max_units: int
    taken_units: int
    fixed_units: int | None
    collection_deadline: Instant
    total_units: int
    total_amount: Decimal
    items: list[PurchaseShareOutput] = Field(default_factory=list)


def purchase_amount(listing: Listing, units: int) -> Decimal:
    price = listing.purchase_unit_price or Decimal(0)
    return (price * units).quantize(Decimal("0.01"))


def share_output(listing: Listing, interaction: Interaction) -> PurchaseShareOutput:
    base = InteractionOutput.model_validate(interaction)
    units = interaction.units or 0
    return PurchaseShareOutput(
        **base.model_dump(),
        unit_price=listing.purchase_unit_price or Decimal(0),
        amount=purchase_amount(listing, units),
    )


async def active_share(
    session: DbSession, listing: Listing, user_id: UUID
) -> Interaction:
    """The caller's accepted share of this purchase."""
    interaction = await session.scalar(
        select(Interaction).where(
            Interaction.listing_id == listing.id,
            Interaction.participant_id == user_id,
            Interaction.status == InteractionStatus.ACCEPTED,
        )
    )
    if interaction is None:
        raise ProblemError(NOT_FOUND)
    return interaction


async def purchase_listing(session: DbSession, listing_id: UUID) -> Listing:
    listing = await session.get(Listing, listing_id)
    if listing is None or listing.kind != "purchase":
        raise ProblemError(NOT_FOUND)
    return listing


async def shares_of(session: DbSession, listing: Listing) -> list[Interaction]:
    return list(
        await session.scalars(
            select(Interaction)
            .where(
                Interaction.listing_id == listing.id,
                Interaction.status == InteractionStatus.ACCEPTED,
            )
            .order_by(Interaction.created_at, Interaction.id)
        )
    )


@router.post("/purchases", status_code=201)
async def publish_purchase(
    data: PurchaseInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> ListingOutput:
    """Publish a group purchase with its unit price and volume bounds."""
    user = await lock_affiliation_user(session, principal.user_id)
    settings: Settings = request.app.state.settings
    unit_label = data.unit_label.strip() if data.unit_label is not None else None
    check_text(data.title, data.description, settings)
    if unit_label is not None and (
        not unit_label or len(unit_label) > settings.listing_title_max_length
    ):
        raise ProblemError(INVALID_CONTENT)
    visibility = data.visibility
    audience = data.audience
    await check_publish_access(session, user, visibility, audience)
    check_expected_publish_area(user, visibility, data.expected_area_id)
    await check_category(session, data.category_id)
    validate_purchase(
        data.price_per_unit,
        data.min_units,
        data.max_units,
        data.collection_deadline,
        settings,
    )
    await publication_quota(session, user.id, settings)
    assert user.city_id is not None  # noqa: S101 - ProfiledUser
    listing = Listing(
        author=user,
        author_id=user.id,
        author_dormitory_id=user.dormitory_id,
        kind="purchase",
        title=data.title,
        description=data.description,
        visibility=visibility,
        audience=audience,
        city_id=user.city_id,
        city=await session.get(City, user.city_id),
        faculty_id=user.faculty_id if visibility == Visibility.FACULTY else None,
        dormitory_id=user.dormitory_id if visibility == Visibility.DORMITORY else None,
        status=ListingStatus.ACTIVE,
        category_id=data.category_id,
        expires_at=data.collection_deadline + settings.listing_lifetime,
        purchase_unit_price=data.price_per_unit,
        purchase_unit_label=unit_label,
        purchase_min_units=data.min_units,
        purchase_max_units=data.max_units,
        purchase_collection_deadline=data.collection_deadline,
        purchase_stage=PurchaseStage.COLLECTING,
    )
    data.apply_trust_threshold(listing)
    session.add(listing)
    await session.flush()
    record(session, listing, user.id, "published", None)
    await schedule_purchase_deadlines(session, listing, settings)
    await expiry_deadline(session, listing)
    return ListingOutput.model_validate(listing)


@router.patch("/{listing_id}/purchase", response_model=ListingOutput)
async def edit_purchase(
    listing_id: UUID,
    data: PurchaseEdit,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> ListingOutput | ProblemResponse:
    """Change price, bounds or deadline while collecting."""
    listing = await locked(session, listing_id)
    if listing.kind != "purchase":
        raise ProblemError(NOT_FOUND)
    if listing.author_id != principal.user_id:
        raise ProblemError(FORBIDDEN)
    if listing.version != data.version:
        return problem_response(
            request,
            STALE,
            params={"version": listing.version},
            current_version=listing.version,
        )
    if listing.purchase_stage != PurchaseStage.COLLECTING:
        raise ProblemError(PURCHASE_CLOSED)
    price = (
        data.price_per_unit
        if data.price_per_unit is not None
        else listing.purchase_unit_price
    )
    min_units = (
        data.min_units if data.min_units is not None else listing.purchase_min_units
    )
    max_units = (
        data.max_units if data.max_units is not None else listing.purchase_max_units
    )
    deadline = (
        data.collection_deadline
        if data.collection_deadline is not None
        else listing.purchase_collection_deadline
    )
    assert price is not None  # noqa: S101 - a purchase row has all fields
    assert min_units is not None  # noqa: S101 - a purchase row has all fields
    assert max_units is not None  # noqa: S101 - a purchase row has all fields
    assert deadline is not None  # noqa: S101 - a purchase row has all fields
    await update_purchase_conditions(
        session,
        listing,
        price=price,
        min_units=min_units,
        max_units=max_units,
        deadline=deadline,
        settings=request.app.state.settings,
    )
    await session.flush()
    return ListingOutput.model_validate(listing)


async def fixed_purchase_for_author(
    session: DbSession, listing_id: UUID, actor_id: UUID
) -> Listing:
    listing = await locked(session, listing_id)
    if listing.kind != "purchase":
        raise ProblemError(NOT_FOUND)
    if listing.author_id != actor_id:
        raise ProblemError(FORBIDDEN)
    require_live(listing)
    if listing.purchase_stage != PurchaseStage.FIXED:
        raise ProblemError(PURCHASE_CLOSED)
    return listing


@router.patch("/{listing_id}/purchase/actual-price")
async def change_actual_purchase_price(
    listing_id: UUID,
    data: ActualPurchasePrice,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> ListingOutput:
    """Recalculate fixed shares and open the penalty-free withdrawal window."""
    listing = await fixed_purchase_for_author(session, listing_id, principal.user_id)
    if (
        listing.purchase_pickup_at is not None
        or listing.purchase_unit_price == data.price_per_unit
        or await purchase_has_marked_payment(session, listing.id)
    ):
        raise ProblemError(CONFLICT)
    settings: Settings = request.app.state.settings
    reason = data.reason.strip()
    if not reason or len(reason) > settings.listing_cancellation_reason_max_length:
        raise ProblemError(
            ACTUAL_PRICE_REASON_INVALID,
            max=settings.listing_cancellation_reason_max_length,
        )
    previous_price = listing.purchase_unit_price
    changed_at = clock.now()
    listing.purchase_price_changed_at = changed_at
    listing.purchase_unit_price = data.price_per_unit
    listing.version += 1
    details = {
        "previous_price": str(previous_price),
        "unit_price": str(data.price_per_unit),
        "withdrawal_until": (
            changed_at + settings.listing_purchase_price_withdrawal_window
        ).isoformat(),
    }
    append_event(
        session,
        listing,
        principal.user_id,
        "purchase_price_changed",
        listing.status,
        reason=reason,
        details=details,
    )
    for share in await accepted_interactions(session, listing.id):
        notify(
            session,
            {share.participant_id},
            "listing.purchase.conditions_changed",
            {
                "listing_id": str(listing.id),
                "interaction_id": str(share.id),
                "reason": reason,
                "amount": str(purchase_amount(listing, share.units or 0)),
                **details,
            },
            message=PURCHASE_CONDITIONS_CHANGED,
        )
    await session.flush()
    return ListingOutput.model_validate(listing)


async def set_purchase_pickup(
    session: DbSession,
    listing: Listing,
    actor_id: UUID,
    data: PurchasePickupInput,
    settings: Settings,
) -> ListingOutput:
    location = validate_meeting(data.time, data.location, settings)
    previous_at = listing.purchase_pickup_at
    previous_location = listing.purchase_pickup_location
    details = {"time": data.time.isoformat(), "location": location}
    if previous_at is not None:
        details["previous_time"] = previous_at.isoformat()
        details["previous_location"] = previous_location or ""
    listing.purchase_pickup_at = data.time
    listing.purchase_pickup_location = location
    listing.version += 1

    append_event(
        session,
        listing,
        actor_id,
        "purchase_payment_started"
        if previous_at is None
        else "purchase_pickup_rescheduled",
        listing.status,
        details=details,
    )
    for share in await accepted_interactions(session, listing.id):
        if previous_at is not None and (
            previous_at != data.time or previous_location != location
        ):
            mark_conditions_changed(share, actor_id)
        await assign_purchase_pickup(session, listing, share, settings)
        action, message = (
            ("scheduled", MEETING_SCHEDULED)
            if previous_at is None
            else ("rescheduled", MEETING_RESCHEDULED)
        )
        append_event(
            session,
            listing,
            actor_id,
            f"meeting_{action}",
            share.status,
            share,
            details=details,
        )
        notify(
            session,
            {share.participant_id},
            f"listing.meeting.{action}",
            {
                "listing_id": str(listing.id),
                "interaction_id": str(share.id),
                **details,
            },
            message=message,
        )
    await session.flush()
    return ListingOutput.model_validate(listing)


@router.post("/{listing_id}/purchase/payment")
async def start_purchase_payment(
    listing_id: UUID,
    data: PurchasePickupInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> ListingOutput:
    """Open payment and schedule the shared pickup."""
    listing = await fixed_purchase_for_author(session, listing_id, principal.user_id)
    if listing.purchase_pickup_at is not None:
        raise ProblemError(CONFLICT)
    return await set_purchase_pickup(
        session,
        listing,
        principal.user_id,
        data,
        request.app.state.settings,
    )


@router.patch("/{listing_id}/purchase/pickup")
async def reschedule_purchase_pickup(
    listing_id: UUID,
    data: PurchasePickupInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> ListingOutput:
    """Move pickup for every accepted share and replace its meeting timers."""
    listing = await fixed_purchase_for_author(session, listing_id, principal.user_id)
    if listing.purchase_pickup_at is None:
        raise ProblemError(CONFLICT)
    return await set_purchase_pickup(
        session,
        listing,
        principal.user_id,
        data,
        request.app.state.settings,
    )


@router.post("/{listing_id}/shares", status_code=201)
async def join_listing_purchase(
    listing_id: UUID,
    data: ShareInput,
    session: DbSession,
    principal: ProfiledUser,
) -> PurchaseShareOutput:
    """Take a share of units; a purchase share is accepted immediately."""
    listing = await locked(session, listing_id)
    user = await user_for(session, principal)
    if listing.kind != "purchase":
        raise ProblemError(CONFLICT)
    check_participant(listing, user)
    await ensure_can_respond(session, user.id, listing.author_id)
    if not await visible(session, listing, user, read_only=False):
        raise ProblemError(NOT_FOUND)
    require_live(listing)
    duplicate = await session.scalar(
        select(Interaction.id).where(
            Interaction.listing_id == listing.id,
            Interaction.participant_id == user.id,
            Interaction.status.in_(
                (InteractionStatus.PENDING, InteractionStatus.ACCEPTED)
            ),
        )
    )
    if duplicate is not None:
        raise ProblemError(PURCHASE_SHARE_EXISTS)
    interaction = await join_purchase(session, listing, user, data.units)
    await session.flush()
    return share_output(listing, interaction)


@router.get("/{listing_id}/shares/me")
async def my_purchase_share(
    listing_id: UUID, session: DbSession, principal: ProfiledUser
) -> PurchaseShareOutput:
    listing = await purchase_listing(session, listing_id)
    interaction = await active_share(session, listing, principal.user_id)
    return share_output(listing, interaction)


@router.patch("/{listing_id}/shares/me")
async def change_my_purchase_share(
    listing_id: UUID,
    data: ShareInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> PurchaseShareOutput:
    """Change the number of units while the purchase is collecting."""
    listing = await locked(session, listing_id)
    if listing.kind != "purchase":
        raise ProblemError(NOT_FOUND)
    interaction = await active_share(session, listing, principal.user_id)
    offer_timeout, open_all_before = offer_timing(request.app.state.settings)
    await change_purchase_units(
        session,
        listing,
        interaction,
        data.units,
        offer_timeout=offer_timeout,
        open_all_before=open_all_before,
    )
    await session.flush()
    return share_output(listing, interaction)


@router.delete("/{listing_id}/shares/me", status_code=204)
async def leave_my_purchase_share(
    listing_id: UUID,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> Response:
    """Leave while collecting or during the actual-price withdrawal window."""
    listing = await locked(session, listing_id)
    if listing.kind != "purchase":
        raise ProblemError(NOT_FOUND)
    interaction = await active_share(session, listing, principal.user_id)
    await leave_purchase(session, listing, interaction, request.app.state.settings)
    await session.flush()
    return Response(status_code=204)


@router.post("/{listing_id}/shares/me/withdrawal", status_code=201)
async def request_my_purchase_withdrawal(
    listing_id: UUID,
    data: WithdrawalInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> PurchaseShareOutput:
    """Ask the organiser to leave a purchase whose composition is fixed."""
    listing = await locked(session, listing_id)
    if listing.kind != "purchase":
        raise ProblemError(NOT_FOUND)
    interaction = await active_share(session, listing, principal.user_id)
    reason = normalized_cancellation_reason(
        data.reason, request.app.state.settings, required=False
    )
    await request_purchase_withdrawal(session, listing, interaction, reason)
    await session.flush()
    return share_output(listing, interaction)


@router.delete("/{listing_id}/shares/me/withdrawal", status_code=204)
async def cancel_my_purchase_withdrawal(
    listing_id: UUID, session: DbSession, principal: ProfiledUser
) -> Response:
    listing = await locked(session, listing_id)
    if listing.kind != "purchase":
        raise ProblemError(NOT_FOUND)
    interaction = await active_share(session, listing, principal.user_id)
    await cancel_purchase_withdrawal(session, interaction)
    await session.flush()
    return Response(status_code=204)


@router.post("/{listing_id}/shares/{interaction_id}/withdrawal/decision")
async def decide_my_purchase_withdrawal(  # noqa: PLR0913, PLR0917 - route fields
    listing_id: UUID,
    interaction_id: UUID,
    data: WithdrawalDecision,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> PurchaseShareOutput:
    """The organiser approves or rejects a participant's withdrawal request."""
    listing = await locked(session, listing_id)
    if listing.kind != "purchase":
        raise ProblemError(NOT_FOUND)
    interaction = await session.get(Interaction, interaction_id)
    if interaction is None or interaction.listing_id != listing.id:
        raise ProblemError(NOT_FOUND)
    offer_timeout, open_all_before = offer_timing(request.app.state.settings)
    await decide_purchase_withdrawal(
        session,
        listing,
        interaction,
        principal.user_id,
        approve=data.approve,
        reason=data.reason,
        offer_timeout=offer_timeout,
        open_all_before=open_all_before,
        settings=request.app.state.settings,
    )
    await session.flush()
    return share_output(listing, interaction)


@router.get("/{listing_id}/shares")
async def purchase_composition(
    listing_id: UUID, request: Request, session: DbSession, principal: ProfiledUser
) -> PurchaseComposition:
    """The whole composition is visible to the organiser only."""
    listing = await purchase_listing(session, listing_id)
    if listing.author_id != principal.user_id:
        raise ProblemError(FORBIDDEN)
    shares = await shares_of(session, listing)
    price = listing.purchase_unit_price or Decimal(0)
    total_units = sum(share.units or 0 for share in shares)
    assert listing.purchase_stage is not None  # noqa: S101 - purchase row
    assert listing.purchase_min_units is not None  # noqa: S101 - purchase row
    assert listing.purchase_max_units is not None  # noqa: S101 - purchase row
    assert listing.purchase_collection_deadline is not None  # noqa: S101 - row
    items = [share_output(listing, share) for share in shares]
    await attach_applicant_trust(session, listing, items, request.app.state.settings)
    return PurchaseComposition(
        listing_id=listing.id,
        stage=PurchaseStage(listing.purchase_stage),
        pickup_at=listing.purchase_pickup_at,
        pickup_location=listing.purchase_pickup_location,
        unit_price=price,
        min_units=listing.purchase_min_units,
        max_units=listing.purchase_max_units,
        taken_units=listing.purchase_taken_units,
        fixed_units=listing.purchase_fixed_units,
        collection_deadline=listing.purchase_collection_deadline,
        total_units=total_units,
        total_amount=purchase_amount(listing, total_units),
        items=items,
    )
