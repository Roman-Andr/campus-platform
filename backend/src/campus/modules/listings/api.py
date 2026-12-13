"""Giveaway endpoints, using the shared listing aggregate."""

import base64
import binascii
import hashlib
import hmac
import json
from collections.abc import Awaitable, Callable, Sequence
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from decimal import Decimal
from typing import Annotated, Any, Literal, Self
from uuid import UUID
from zoneinfo import ZoneInfo

from fastapi import Depends, Query, Request, Response
from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    SerializerFunctionWrapHandler,
    model_serializer,
    model_validator,
)
from pydantic.json_schema import SkipJsonSchema
from sqlalchemy import (
    ColumnElement,
    Select,
    and_,
    case,
    delete,
    or_,
    select,
)
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import contains_eager, joinedload, with_expression

from campus.core import clock
from campus.core.audit import record_action
from campus.core.config import Settings
from campus.core.db import Entity
from campus.core.deadlines import schedule_deadline
from campus.core.i18n import N_
from campus.core.web import (
    DbSession,
    Page,
    PageQuery,
    Problem,
    ProblemError,
    api_router,
    request_locale,
)
from campus.core.web.auth import CurrentUser
from campus.core.web.datetimes import Instant
from campus.core.web.pagination import (
    INVALID_CURSOR,
    PageParams,
    cursor_key,
    paginate,
    sort_by,
)
from campus.core.web.problems import (
    NOT_FOUND,
    ProblemResponse,
    ProblemType,
    problem_response,
)
from campus.modules.identity import (
    Permissions,
    ProfiledUser,
    Role,
    User,
    blocked_between,
    confirmed_areas,
    lock_affiliation_user,
    require_roles,
)
from campus.modules.listings.embedding_models import open_listing
from campus.modules.listings.feed import (
    MAX_SEARCH_LENGTH,
    ListingCatalog,
    ListingFeedFilters,
    feed_scope,
    lock_publication_window,
    unblocked_listing,
)
from campus.modules.listings.models import (
    FOOD_CATEGORY_ID,
    LOST_AND_FOUND_KIND,
    PERMANENT_KINDS,
    SIGNUP_KINDS,
    AttendanceMode,
    Audience,
    CancellationActor,
    Category,
    CompletionMethod,
    Favorite,
    Interaction,
    InteractionStatus,
    Item,
    LessonOption,
    LessonOptionStatus,
    Listing,
    ListingEvent,
    ListingStatus,
    LostAndFound,
    LostAndFoundCategory,
    LostAndFoundDirection,
    LostAndFoundDocument,
    Meeting,
    MeetingStatus,
    NoMeetingConfirmation,
    PurchaseStage,
    Skill,
    SkillDirection,
    SkillFormat,
    Visibility,
    WaitlistEntry,
    WaitlistStatus,
)
from campus.modules.listings.search import encode_search_cursor, search_query
from campus.modules.listings.service import (
    AREA_KINDS,
    CONFLICT,
    EXCHANGE_OFFER_DUPLICATE,
    FORBIDDEN,
    HELP_DEADLINE_INVALID,
    INVALID_CATEGORY,
    INVALID_CONTENT,
    INVALID_EXCHANGE_OFFER,
    INVALID_EXCHANGE_TERMS,
    INVALID_LESSON_OPTIONS,
    ITEM_KINDS,
    LOAN_PERIOD_INVALID,
    MEETING_PROPOSED,
    MEETING_RESCHEDULED,
    MEETING_SCHEDULED,
    MEETING_STALE,
    MEETING_STATE,
    OFFER_PENDING,
    RATE_LIMIT,
    RELATED_INTERACTION_STATUSES,
    RESERVE_SELECTION_KINDS,
    STALE,
    accept_lesson_option,
    accepted_interactions,
    active_offer,
    active_waitlist,
    append_event,
    author_response_due_at,
    cancel_listing_by_author,
    cancel_purchase,
    change_listing,
    claim_offer,
    confirm_no_meeting,
    decline_offer,
    ensure_can_respond,
    extend_reservation,
    interaction_start,
    is_late_cancellation,
    join_waitlist,
    leave_waitlist,
    listing_access,
    locked,
    mark_conditions_changed,
    meets_trust_threshold,
    no_meeting_confirmations,
    no_meeting_time,
    normalized_cancellation_reason,
    offer_revision,
    offer_timing,
    propose_lesson_counter,
    purchase_has_marked_payment,
    purchase_price_withdrawal_open,
    rate_limit,
    record,
    record_meeting,
    require_current_offer,
    require_live,
    require_no_meeting,
    schedule_author_response,
    schedule_meeting_reminders,
    transition,
    validate_lesson_slot,
    validate_meeting,
    visible,
    waitlist_position,
)
from campus.modules.notifications import notify
from campus.modules.publications import Page as CommunityPage
from campus.modules.publications import PageKind, Publication, require_club_editor
from campus.modules.university import AccountType, City, Dormitory, Faculty

router = api_router(
    prefix="/listings",
    tags=["Listings"],
    responses={
        403: {"model": Problem},
        404: {"model": Problem},
        409: {"model": Problem},
        429: {"model": Problem},
    },
)
publication_admin_router = api_router(
    prefix="/publications",
    tags=["administration"],
    dependencies=[Depends(require_roles(Role.ADMINISTRATOR))],
)
ADMIN_PUBLICATION_SCOPES = (Visibility.CITY, Visibility.UNIVERSITY)
PIN_DEADLINE_INVALID = ProblemType(
    "publication_pin_deadline_invalid",
    422,
    N_("The pin deadline must be in the future."),
)
PUBLICATION_CITY_INVALID = ProblemType(
    "publication_city_invalid", 422, N_("Choose a campus city.")
)


class TrustThresholdInput(BaseModel):
    trust_min_completed: int | None = Field(
        default=None,
        ge=0,
        le=2_147_483_647,
        description="Minimum completed interactions, or zero for no minimum.",
    )
    trust_no_uncontested_no_shows: bool | None = None

    def apply_trust_threshold(self, listing: Listing) -> None:
        if self.trust_min_completed is not None:
            listing.trust_min_completed = self.trust_min_completed
        if self.trust_no_uncontested_no_shows is not None:
            listing.trust_no_uncontested_no_shows = self.trust_no_uncontested_no_shows


class ItemInput(TrustThresholdInput):
    model_config = ConfigDict(extra="forbid")
    title: str
    description: str
    visibility: Visibility = Visibility.CITY
    audience: Audience = Audience.STUDENTS
    category_id: UUID | None = None
    draft: bool = False


class FoodPublicationInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    food_expires_at: Instant | None = Field(
        default=None,
        description="Food only. Omit for the configured lifetime from publication.",
    )


class GiveawayInput(ItemInput, FoodPublicationInput):
    pass


class ExchangeInput(ItemInput):
    exchange_terms: str | None = Field(
        default=None,
        description="What the author wants in return. Blank means no preference.",
    )


class LoanInput(ItemInput):
    """An item lent for an author-set period, counted from the handover."""

    loan_days: int = Field(
        ge=1,
        description=(
            "The author's loan period in days; the return deadline is the"
            " confirmed handover plus this period."
        ),
    )


PointsDuration = Annotated[int, Field(strict=True, gt=0, multiple_of=30, le=2**31 - 1)]


class SkillInput(TrustThresholdInput):
    model_config = ConfigDict(extra="forbid")
    title: str
    description: str
    points_duration_minutes: PointsDuration | None = Field(
        default=None,
        description="Duration for paid help or lessons in minutes. Null means free.",
    )
    direction: SkillDirection
    visibility: Visibility = Visibility.CITY
    audience: Audience = Audience.STUDENTS
    category_id: UUID
    tags: list[str] = Field(default_factory=list)
    preferred_format: SkillFormat = Field(
        default=SkillFormat.ANY,
        description=(
            "The author's preference. Each lesson option specifies its own format."
        ),
    )


class ExchangeOfferInput(BaseModel):
    """What a participant offers in exchange for the author's item."""

    model_config = ConfigDict(extra="forbid")
    description: str


class LessonSlotInput(BaseModel):
    """One proposed lesson time with a place or an online flag."""

    model_config = ConfigDict(extra="forbid")
    time: Instant
    location: str | None = None
    online: bool = False

    @model_validator(mode="after")
    def _exactly_one_place(self) -> Self:
        if self.online == (self.location is not None):
            raise ValueError("give a place or set online, but not both")
        return self


class LessonInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    options: list[LessonSlotInput]


class LessonAcceptInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    option_id: UUID


class HelpRequestInput(TrustThresholdInput):
    """A help request stays relevant only until its author-set deadline."""

    model_config = ConfigDict(extra="forbid")
    title: str
    description: str
    visibility: Visibility = Visibility.CITY
    audience: Audience = Audience.STUDENTS
    category_id: UUID | None = None
    points_duration_minutes: PointsDuration | None = Field(
        default=None,
        description="Duration for paid help or lessons in minutes. Null means free.",
    )
    actual_until: Instant = Field(
        description="When the request stops being relevant; not after its lifetime."
    )
    help_location: str | None = Field(
        default=None, description="Optional location suggested by the author."
    )


class HelpDraftPublicationInput(HelpRequestInput):
    version: int = Field(ge=1)
    expected_area_id: UUID | None = None


class LostAndFoundInput(BaseModel):
    """Publish an item notice or a privacy-limited document notice."""

    model_config = ConfigDict(extra="forbid")
    direction: LostAndFoundDirection
    category: LostAndFoundCategory
    place: str
    occurred_on: date
    document_type: LostAndFoundDocument | SkipJsonSchema[None] = None
    title: str | None = Field(default=None, description="Item notices only.")
    description: str | None = Field(default=None, description="Item notices only.")
    photo_ids: list[UUID] = Field(
        default_factory=list, description="Item notices only."
    )
    visibility: Visibility = Visibility.CITY
    audience: Audience = Audience.STUDENTS
    expected_area_id: UUID | None = None


class LostAndFoundOutput(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    direction: LostAndFoundDirection
    category: LostAndFoundCategory
    place: str | None
    occurred_on: date
    document_type: LostAndFoundDocument | SkipJsonSchema[None] = Field(
        default=None, exclude_if=lambda value: value is None
    )


class LostAndFoundResponseInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    description: str | None = Field(
        default=None,
        description="Required for a found notice. Visible to the author and claimant.",
    )


class ListingEdit(TrustThresholdInput):
    model_config = ConfigDict(extra="forbid")
    title: str
    description: str
    version: int = Field(ge=1)
    pinned_until: Instant | None = None
    category_id: UUID | None = None
    points_duration_minutes: (
        Annotated[int, Field(strict=True, ge=0, multiple_of=30, le=2**31 - 1)] | None
    ) = Field(
        default=None,
        description=(
            "Help and skill only. Omit to keep the terms; zero or null means free."
        ),
    )
    exchange_terms: str | None = Field(
        default=None,
        description=(
            "Exchange only. Omit to keep the existing terms. Send null or blank"
            " to clear them."
        ),
    )

    tags: list[str] | None = Field(
        default=None, description="Skill only. Omit to keep tags, or send [] to clear."
    )
    preferred_format: SkillFormat | None = Field(
        default=None, description="Skill only. Omit to keep the preferred format."
    )
    help_location: str | None = Field(
        default=None,
        description=(
            "Help only. Omit to keep the location, or send null or blank to clear."
        ),
    )


class ListingOutput(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    author_name: str
    author_id: UUID
    kind: str
    title: str
    description: str
    exchange_terms: str | None = Field(
        default=None, description="What the author wants in return, if specified."
    )
    visibility: Visibility
    audience: Audience
    city_id: UUID
    city_timezone: str
    dormitory_id: UUID | None
    faculty_id: UUID | None
    status: ListingStatus
    version: int
    created_at: Instant
    expires_at: Instant | None
    is_food: bool = False
    category_id: UUID | None
    club_page_id: UUID | None = None
    direction: SkillDirection | None = Field(
        default=None, description="Direction of a skill listing; null otherwise."
    )
    tags: list[str] = Field(default_factory=list)
    preferred_format: SkillFormat | None = Field(
        default=None, description="Preferred lesson format for a skill listing."
    )
    help_location: str | None = Field(
        default=None, description="Suggested location for a help request."
    )
    points_duration_minutes: PointsDuration | None = Field(
        default=None,
        description="Duration for paid help or lessons in minutes. Null means free.",
    )
    lost_and_found_details: LostAndFoundOutput | SkipJsonSchema[None] = Field(
        default=None, exclude_if=lambda value: value is None
    )
    loan_days: int | None = Field(
        default=None,
        description=(
            "The author's loan period in days; null for every other kind."
            " The return deadline is the confirmed handover plus this period."
        ),
    )
    pinned_until: Instant | None = None
    hidden_reason: str | None
    trust_min_completed: int = 0
    trust_no_uncontested_no_shows: bool = False
    event_starts_at: Instant | None = None
    event_ends_at: Instant | None = Field(
        default=None, description="Event end or ride check-in cutoff."
    )
    ride_destination: str | SkipJsonSchema[None] = Field(
        default=None, exclude_if=lambda value: value is None
    )
    event_location: str | None = None
    event_capacity: int | None = None
    event_attendance_mode: AttendanceMode | None = Field(
        default=None,
        description="Attendance mode for events and rides.",
    )
    remaining_places: int | None = None
    purchase_unit_price: Decimal | None = Field(
        default=None, description="Price of one unit of a group purchase."
    )
    purchase_unit_label: str | None = None
    purchase_min_units: int | None = None
    purchase_max_units: int | None = None
    purchase_taken_units: int = 0
    purchase_fixed_units: int | None = None
    purchase_collection_deadline: Instant | None = None
    purchase_stage: PurchaseStage | None = None
    purchase_payment_started: bool = Field(
        default=False,
        description="Whether the organiser opened payment and set pickup.",
    )
    help_executor_name: str | None = Field(
        default=None,
        description=(
            "Current help executor's name, returned on listing detail only"
            " to the author and the selected executor."
        ),
    )
    favorite: bool = Field(
        default=False, description="Whether the current user bookmarked it."
    )
    archived_at: Instant | None = Field(
        description="When the listing entered the archive; null outside it."
    )
    purged_at: Instant | None = Field(
        description=(
            "When archive cleanup removed the description and photos;"
            " a purged listing cannot be published again."
        )
    )
    preview_url: str | None = Field(
        default=None,
        description="Signed link to the first photo's preview; null without photos.",
    )
    preview_file_id: UUID | None = Field(
        default=None,
        description="The photo whose preview is linked; null without photos.",
    )
    preview_expires_at: Instant | None = Field(
        default=None,
        description="When the preview link expires; null without photos.",
    )


@dataclass(frozen=True, slots=True)
class Preview:
    """A signed preview of the first listing photo, issued by its module."""

    file_id: UUID
    url: str
    expires_at: datetime


type PreviewLoader = Callable[
    [AsyncSession, Settings, Sequence[UUID]], Awaitable[dict[UUID, Preview]]
]

preview_loaders: dict[str, PreviewLoader] = {}


def register_preview_loader(
    name: str,
) -> Callable[[PreviewLoader], PreviewLoader]:
    """Decorator: issue signed previews of listing photos; see the files module."""

    def decorator(loader: PreviewLoader) -> PreviewLoader:
        if name in preview_loaders:
            msg = f"a preview loader {name!r} is already registered"
            raise ValueError(msg)
        preview_loaders[name] = loader
        return loader

    return decorator


async def attach_previews(
    session: DbSession, settings: Settings, items: Sequence[ListingOutput]
) -> None:
    """Add the first photo's preview to already visible listings.

    A single query serves the whole page: a feed row must not cost a photo
    request. Visibility is decided by the endpoint that selected the rows;
    this helper never widens it.
    """
    if not items or not preview_loaders:
        return
    ids = [item.id for item in items]
    previews: dict[UUID, Preview] = {}
    for loader in preview_loaders.values():
        previews.update(await loader(session, settings, ids))
    for item in items:
        preview = previews.get(item.id)
        if preview is not None:
            item.preview_url = preview.url
            item.preview_file_id = preview.file_id
            item.preview_expires_at = preview.expires_at


class MeetingOutput(BaseModel):
    """The effective meeting plus the proposal awaiting an answer, if any."""

    model_config = ConfigDict(from_attributes=True)
    id: UUID
    version: int
    status: MeetingStatus
    scheduled_at: Instant | None
    location: str | None
    online: bool
    scheduled_by_id: UUID | None
    proposed_at: Instant | None
    proposed_location: str | None
    proposed_by_id: UUID | None


class LessonOptionOutput(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    position: int
    time: Instant
    location: str | None
    online: bool
    proposed_by_id: UUID
    status: LessonOptionStatus


class ApplicantTrust(BaseModel):
    rating: float | None = Field(
        description="Published rating; null when there are too few reviews."
    )
    completed_interactions: int
    uncontested_no_shows: int
    meets_threshold: bool


class InteractionOutput(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    listing_id: UUID
    participant_name: str
    applicant_trust: ApplicantTrust | SkipJsonSchema[None] = Field(
        default=None,
        exclude_if=lambda value: value is None,
        description="Trust information available to the listing author.",
    )
    participant_id: UUID
    status: InteractionStatus
    stage: str | None
    response_due_at: Instant | None
    executor: bool = Field(
        description="Whether this is the selected help or lost-and-found response."
    )
    reservation_due_at: Instant | None = Field(
        default=None,
        description=(
            "When an accepted item reservation ends; extended to the meeting"
            " time once a meeting is scheduled."
        ),
    )
    return_due_at: Instant | None = Field(
        default=None,
        description=(
            "When a lent item is due back: the confirmed handover plus the"
            " author's loan period; null until the handover and after the"
            " return or cancellation."
        ),
    )
    overdue: bool = Field(
        default=False,
        description=(
            "Whether a loan is past its return deadline. A flag, not a status:"
            " an overdue loan stays accepted until it is returned or marked"
            " 'not returned'."
        ),
    )
    offer_description: str | None = Field(
        default=None,
        description="The item a participant offers for an exchange; null otherwise.",
    )
    claim_description: str | None = Field(
        default=None,
        description="The private description from a claimant of a found item.",
    )
    units: int | None = Field(
        default=None, description="Units taken in a group purchase; null otherwise."
    )
    leave_requested_at: Instant | None = Field(
        default=None,
        description="When a participant asked to leave a fixed purchase.",
    )
    cancelled_by: CancellationActor | None = Field(
        default=None, description="Who cancelled the interaction; null otherwise."
    )
    cancellation_reason: str | None = Field(
        default=None, description="The reason recorded for the cancellation."
    )
    late_cancelled: bool = Field(
        default=False,
        description="Whether this participant cancellation counted as late.",
    )
    meeting: MeetingOutput | None
    options: list[LessonOptionOutput] = Field(
        default_factory=list,
        description="Time options of a skill lesson; empty for other types.",
    )
    completion_method: CompletionMethod | None = Field(
        default=None,
        description="How the interaction was completed; null until completion.",
    )
    completed_at: Instant | None = None
    completion_weight: float | None = Field(
        default=None,
        description="Weight of a review of the completed interaction.",
    )
    without_meeting: bool = Field(
        default=False,
        description="Whether the interaction was completed by mutual confirmation.",
    )


class NoMeetingConfirmationOutput(BaseModel):
    """One participant's consent to complete the interaction without a meeting."""

    participant_id: UUID
    confirmed_at: Instant


class NoMeetingOutput(BaseModel):
    """Mutual confirmation state of an online lesson or help interaction."""

    listing_id: UUID
    interaction_id: UUID
    status: InteractionStatus
    method: CompletionMethod = CompletionMethod.NO_MEETING
    agreed_at: Instant | None = Field(
        description="Agreed server moment; null before the first consent of help."
    )
    confirmed_by_me: bool
    confirmed_by_other: bool
    confirmations: list[NoMeetingConfirmationOutput]
    completed: bool
    completed_at: Instant | None
    completion_method: CompletionMethod | None
    rating_weight: float | None


class ExchangeOfferList(BaseModel):
    items: list[InteractionOutput]


class ParticipationListing(BaseModel):
    """Enough of the listing to show a participation row without a fetch."""

    model_config = ConfigDict(from_attributes=True)
    id: UUID
    kind: str
    title: str
    status: ListingStatus
    city_timezone: str
    lost_and_found_details: LostAndFoundOutput | SkipJsonSchema[None] = Field(
        default=None, exclude_if=lambda value: value is None
    )
    purchase_unit_price: Decimal | None = None


class ParticipationOutput(InteractionOutput):
    created_at: Instant
    listing: ParticipationListing


class FavoriteRow(BaseModel):
    model_config = ConfigDict(from_attributes=True, arbitrary_types_allowed=True)
    listing_id: UUID
    created_at: datetime
    available: bool
    listing: Listing


def omit_null(schema: dict[str, Any]) -> None:
    """Describe an optional object as a plain reference, not a null union."""
    [ref] = [item for item in schema.pop("anyOf") if item.get("type") != "null"]
    schema.update(ref)
    schema.pop("default", None)


class FavoriteOutput(BaseModel):
    listing_id: UUID
    created_at: Instant
    available: bool = Field(
        description="False when the listing is no longer available to the viewer."
    )
    listing: ListingOutput | None = Field(
        default=None,
        description="The listing; absent, with no content, when unavailable.",
        json_schema_extra=omit_null,
    )

    # Unannotated on purpose: a return annotation would replace the schema.
    @model_serializer(mode="wrap")
    def _omit_listing(self, handler: SerializerFunctionWrapHandler):  # type: ignore[no-untyped-def]
        data = handler(self)
        if data.get("listing") is None:
            data.pop("listing", None)
        return data


class TransitionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    status: InteractionStatus
    reason: str | None = None


class CancelListingInput(BaseModel):
    """The author's explanation; required when accepted interactions exist."""

    model_config = ConfigDict(extra="forbid")
    reason: str | None = None
    refunds_confirmed: bool | None = None


class ListingCancellationPreview(BaseModel):
    accepted_interactions: int
    reason_required: bool
    can_cancel: bool
    reason_max_length: int
    refunds_required: bool = False


class InteractionCancellationPreview(BaseModel):
    """What a participant sees before cancelling an accepted interaction."""

    allowed: bool
    late: bool
    reason_max_length: int
    requires_approval: bool = Field(
        default=False,
        description="A fixed purchase share needs the organiser's approval.",
    )
    starts_at: Instant | None = Field(
        default=None,
        description="The meeting or event start used for the late-cancel threshold.",
    )


class MeetingProposalInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    time: Instant
    location: str


class MeetingAcceptInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    version: int = Field(ge=1)


class EventOutput(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    interaction_id: UUID | None
    waitlist_entry_id: UUID | None
    actor_id: UUID | None
    action: str
    previous_status: str | None
    status: str
    version: int
    created_at: Instant
    reason: str | None
    stage: str | None
    details: dict[str, Any] | None
    via_assistant: bool
    offline_qr: bool


class WaitlistEntryOutput(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    listing_id: UUID
    participant_name: str
    participant_id: UUID
    status: WaitlistStatus
    position: int | None = None
    offered_at: Instant | None
    offer_revision: str | None = None
    offer_expires_at: Instant | None
    interaction_id: UUID | None
    units: int | None = Field(
        default=None, description="Requested units of a purchase queue position."
    )
    offer_units: int | None = Field(
        default=None, description="Units held by the active purchase offer."
    )
    created_at: Instant


class WaitlistQueue(BaseModel):
    items: list[WaitlistEntryOutput]


def waitlist_output(entry: WaitlistEntry, position: int | None) -> WaitlistEntryOutput:
    return WaitlistEntryOutput(
        id=entry.id,
        listing_id=entry.listing_id,
        participant_name=entry.participant_name,
        participant_id=entry.participant_id,
        status=WaitlistStatus(entry.status),
        position=position,
        offered_at=entry.offered_at,
        offer_revision=offer_revision(entry),
        offer_expires_at=entry.offer_expires_at,
        interaction_id=entry.interaction_id,
        units=entry.units,
        offer_units=entry.offer_units,
        created_at=entry.created_at,
    )


async def own_waitlist_output(
    session: DbSession, entry: WaitlistEntry
) -> WaitlistEntryOutput:
    return waitlist_output(entry, await waitlist_position(session, entry))


def check_text(title: str, description: str, settings: Settings) -> None:
    if (
        not title.strip()
        or not description.strip()
        or len(title) > settings.listing_title_max_length
        or len(description) > settings.listing_description_max_length
    ):
        raise ProblemError(INVALID_CONTENT)


def normalize_exchange_terms(value: str | None, settings: Settings) -> str | None:
    terms = value.strip() if value is not None else ""
    if len(terms) > settings.listing_description_max_length:
        raise ProblemError(INVALID_EXCHANGE_TERMS)
    return terms or None


INVALID_SKILL_TAGS = ProblemType(
    "listing_skill_tags_invalid",
    422,
    N_("Invalid skill tags"),
    N_("Use up to {count} tags, each between 1 and {length} characters."),
)
INVALID_HELP_LOCATION = ProblemType(
    "listing_help_location_invalid",
    422,
    N_("Invalid help location"),
    N_("Use up to {length} characters for the location."),
)


LOST_AND_FOUND_PLACE_INVALID = ProblemType(
    "lost_and_found_place_invalid",
    422,
    N_("Invalid lost-and-found place"),
    N_("Enter a place of up to {length} characters."),
)
LOST_AND_FOUND_DATE_INVALID = ProblemType(
    "lost_and_found_date_invalid",
    422,
    N_("Invalid lost-and-found date"),
    N_("The date cannot be in the future."),
)
LOST_AND_FOUND_CLAIM_INVALID = ProblemType(
    "lost_and_found_claim_invalid",
    422,
    N_("Invalid ownership claim"),
    N_("Describe the item in up to {length} characters."),
)

DOCUMENT_TITLES = {
    LostAndFoundDocument.STUDENT_ID: N_("Student ID"),
    LostAndFoundDocument.ACCESS_CARD: N_("Campus pass"),
    LostAndFoundDocument.PASSPORT: N_("Passport"),
    LostAndFoundDocument.OTHER: N_("Other document"),
}


def notice_text(
    data: LostAndFoundInput, place: str, settings: Settings
) -> tuple[str, str]:
    if data.category == LostAndFoundCategory.DOCUMENT:
        if (
            data.document_type is None
            or data.title is not None
            or data.description is not None
        ):
            raise ProblemError(INVALID_CONTENT)
        return DOCUMENT_TITLES[data.document_type], place
    if data.document_type is not None or data.title is None or data.description is None:
        raise ProblemError(INVALID_CONTENT)
    title, description = data.title.strip(), data.description.strip()
    if "\x00" in title or "\x00" in description:
        raise ProblemError(INVALID_CONTENT)
    check_text(title, description, settings)
    return title, description


def normalize_skill_tags(values: list[str], settings: Settings) -> list[str]:
    tags = list(dict.fromkeys(value.strip().lower() for value in values))
    if len(tags) > settings.listing_tags_max or any(
        not tag or "\x00" in tag or len(tag) > settings.listing_tag_max_length
        for tag in tags
    ):
        raise ProblemError(
            INVALID_SKILL_TAGS,
            count=settings.listing_tags_max,
            length=settings.listing_tag_max_length,
        )
    return tags


def normalize_help_location(value: str | None, settings: Settings) -> str | None:
    location = (value or "").strip()
    if "\x00" in location or len(location) > settings.listing_help_location_max_length:
        raise ProblemError(
            INVALID_HELP_LOCATION, length=settings.listing_help_location_max_length
        )
    return location or None


def apply_service_details(
    listing: Listing, data: ListingEdit, settings: Settings
) -> None:
    if data.tags is not None or data.preferred_format is not None:
        skill = listing.skill
        if skill is None:
            raise ProblemError(INVALID_CONTENT)
        if data.tags is not None:
            skill.tags = normalize_skill_tags(data.tags, settings)
        if data.preferred_format is not None:
            skill.preferred_format = data.preferred_format
    if "points_duration_minutes" in data.model_fields_set:
        if listing.kind not in ("help", "skill") and data.points_duration_minutes:
            raise ProblemError(INVALID_CONTENT)
        listing.points_duration_minutes = data.points_duration_minutes or None
    if "help_location" in data.model_fields_set:
        if listing.kind != "help":
            raise ProblemError(INVALID_CONTENT)
        listing.help_location = normalize_help_location(data.help_location, settings)


def lesson_slots(
    data: LessonInput, settings: Settings
) -> list[tuple[datetime, str | None, bool]]:
    """Validate the option count, times and places of a lesson request."""
    if not (
        settings.lesson_options_min <= len(data.options) <= settings.lesson_options_max
    ):
        raise ProblemError(
            INVALID_LESSON_OPTIONS,
            min=settings.lesson_options_min,
            max=settings.lesson_options_max,
        )
    return [
        validate_lesson_slot(option.time, option.location, option.online, settings)
        for option in data.options
    ]


def add_lesson_slots(
    interaction: Interaction,
    slots: Sequence[tuple[datetime, str | None, bool]],
    proposer_id: UUID,
) -> None:
    """Attach validated options in their request order."""
    for position, (time, location, online) in enumerate(slots):
        interaction.options.append(
            LessonOption(
                position=position,
                time=time,
                location=location,
                online=online,
                proposed_by_id=proposer_id,
                status=LessonOptionStatus.PROPOSED,
            )
        )


def lesson_details(
    slots: Sequence[tuple[datetime, str | None, bool]],
) -> list[dict[str, Any]]:
    return [
        {"time": time.isoformat(), "location": location, "online": online}
        for time, location, online in slots
    ]


def new_lesson(
    listing: Listing,
    participant_id: UUID,
    settings: Settings,
    proposer_id: UUID,
) -> Interaction:
    """An unlimited-capacity application with an author response deadline."""
    now = clock.now()
    return Interaction(
        listing_id=listing.id,
        participant_id=participant_id,
        slot=None,
        response_due_at=(
            now + settings.listing_response_timeout
            if proposer_id != listing.author_id
            else None
        ),
        meeting=None,
        options=[],
    )


async def user_for(session: DbSession, principal: CurrentUser) -> User:
    user = await session.get(User, principal.user_id)
    assert user is not None  # noqa: S101 - authenticated accounts persist
    return user


async def check_publish_access(
    session: DbSession,
    user: User,
    visibility: Visibility,
    audience: Audience,
    *,
    draft: bool = False,
) -> None:
    """Shared rules of user-created listings."""
    if visibility == Visibility.UNIVERSITY:
        raise ProblemError(FORBIDDEN)
    if user.account_type not in (AccountType.STUDENT, AccountType.EMPLOYEE):
        raise ProblemError(FORBIDDEN)
    if user.account_type == AccountType.EMPLOYEE and audience != Audience.COMMUNITY:
        raise ProblemError(FORBIDDEN)
    if visibility == Visibility.DORMITORY and (
        user.dormitory_id is None or user.account_type == AccountType.EMPLOYEE
    ):
        raise ProblemError(FORBIDDEN)
    kind = AREA_KINDS.get(visibility)
    if (
        not draft
        and kind is not None
        and (
            user.account_type != AccountType.STUDENT
            or kind not in await confirmed_areas(session, user)
        )
    ):
        raise ProblemError(FORBIDDEN)


def check_expected_publish_area(
    user: User, visibility: Visibility, expected_area_id: UUID | None
) -> None:
    """Keep a locally drafted listing in the area the editor selected."""
    current_area_id = {
        Visibility.CITY: user.city_id,
        Visibility.FACULTY: user.faculty_id,
        Visibility.DORMITORY: user.dormitory_id,
    }.get(visibility)
    if expected_area_id is not None and expected_area_id != current_area_id:
        raise ProblemError(FORBIDDEN)


# Never-published Help drafts discarded by the owner are not archive cards.
DISCARDED_HELP_DRAFT = "owner_discarded_help_draft"


async def readable(
    session: DbSession, listing_id: UUID, user: User, *, member_only: bool = False
) -> Listing:
    listing = await session.get(Listing, listing_id)
    if listing is None:
        raise ProblemError(NOT_FOUND)
    if listing.hidden_reason == DISCARDED_HELP_DRAFT and listing.purged_at is not None:
        raise ProblemError(NOT_FOUND)
    if listing.author_id == user.id:
        return listing
    # Existing participants retain the card needed to finish and review,
    # also after a block: blocking never cancels a started interaction.
    started = await session.scalar(
        select(Interaction.id).where(
            Interaction.listing_id == listing.id,
            Interaction.participant_id == user.id,
            Interaction.status.in_(RELATED_INTERACTION_STATUSES),
        )
    )
    if await blocked_between(session, user.id, listing.author_id):
        if started is None:
            raise ProblemError(NOT_FOUND)
        return listing
    access = await listing_access(session, user, member_only=member_only)
    if await visible(session, listing, user, access):
        return listing
    # A finished, rejected or cancelled application still preserves the
    # historical card for a participant whose account lost visibility.
    historical = await session.scalar(
        select(Interaction.id).where(
            Interaction.listing_id == listing.id,
            Interaction.participant_id == user.id,
        )
    )
    if historical is None:
        raise ProblemError(NOT_FOUND)
    return listing


@router.post("/giveaways", status_code=201)
async def publish_giveaway(
    data: GiveawayInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> ListingOutput:
    user = await lock_affiliation_user(session, principal.user_id)
    settings: Settings = request.app.state.settings
    check_text(data.title, data.description, settings)
    await check_publish_access(
        session, user, data.visibility, data.audience, draft=data.draft
    )
    if data.category_id is not None or not data.draft:
        await check_category(session, data.category_id, kind="giveaway")
    expires_at = publication_expiry(data.category_id, data.food_expires_at, settings)
    if not data.draft:
        await publication_quota(session, user.id, settings)
    assert user.city_id is not None  # noqa: S101 - ProfiledUser
    listing = Listing(
        author=user,
        author_id=user.id,
        author_dormitory_id=user.dormitory_id,
        kind="giveaway",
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
        status=ListingStatus.DRAFT if data.draft else ListingStatus.ACTIVE,
        category_id=data.category_id,
        expires_at=None if data.draft else expires_at,
    )
    data.apply_trust_threshold(listing)
    session.add(listing)
    await session.flush()
    session.add(Item(listing_id=listing.id, mode="giveaway"))
    record(
        session, listing, user.id, "draft_created" if data.draft else "published", None
    )
    if not data.draft:
        await expiry_deadline(session, listing)
    return ListingOutput.model_validate(listing)


@router.post("/loans", status_code=201)
async def publish_loan(
    data: LoanInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> ListingOutput:
    """Publish an item to lend with the author's return period.

    The period is stored once, on the item details, and turned into a return
    deadline when the handover is confirmed: a listing published long before
    the meeting does not carry a stale absolute date.
    """
    user = await lock_affiliation_user(session, principal.user_id)
    settings: Settings = request.app.state.settings
    check_text(data.title, data.description, settings)
    await check_publish_access(
        session, user, data.visibility, data.audience, draft=data.draft
    )
    if data.category_id is not None or not data.draft:
        await check_category(session, data.category_id)
    if not data.draft:
        await publication_quota(session, user.id, settings)
    if data.loan_days > settings.loan_period_max_days:
        raise ProblemError(LOAN_PERIOD_INVALID, max=settings.loan_period_max_days)
    assert user.city_id is not None  # noqa: S101 - ProfiledUser
    listing = Listing(
        author=user,
        author_id=user.id,
        author_dormitory_id=user.dormitory_id,
        kind="loan",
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
        status=ListingStatus.DRAFT if data.draft else ListingStatus.ACTIVE,
        category_id=data.category_id,
        expires_at=None if data.draft else clock.now() + settings.listing_lifetime,
        item=Item(mode="loan", loan_days=data.loan_days),
    )
    data.apply_trust_threshold(listing)
    session.add(listing)
    await session.flush()
    record(
        session, listing, user.id, "draft_created" if data.draft else "published", None
    )
    if not data.draft:
        await expiry_deadline(session, listing)
    return ListingOutput.model_validate(listing)


async def create_private_help_draft(
    session: AsyncSession,
    settings: Settings,
    owner_id: UUID,
    title: str,
    description: str,
) -> Listing:
    """Stage a private Help draft in the confirmed photo transaction."""
    user = await lock_affiliation_user(session, owner_id)
    if (
        not user.profile_complete
        or user.city_id is None
        or user.deletion_due_at is not None
    ):
        raise ProblemError(FORBIDDEN)
    audience = (
        Audience.COMMUNITY
        if user.account_type == AccountType.EMPLOYEE
        else Audience.STUDENTS
    )
    check_text(title, description, settings)
    await check_publish_access(session, user, Visibility.CITY, audience, draft=True)
    listing = Listing(
        author_id=owner_id,
        author_dormitory_id=user.dormitory_id,
        kind="help",
        title=title,
        description=description,
        visibility=Visibility.CITY,
        audience=audience,
        city_id=user.city_id,
        status=ListingStatus.DRAFT,
    )
    session.add(listing)
    await session.flush()
    # History only: no publication quota, public index, notice or deadline.
    append_event(session, listing, owner_id, "draft_created", None, via_assistant=True)
    return listing


@router.post("/help-requests", status_code=201)
async def publish_help_request(
    data: HelpRequestInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> ListingOutput:
    """Publish a help request with an author-set relevance deadline.

    The deadline is the listing's expiry: the request leaves the feed and
    closes automatically at that time unless the author has selected an
    executor. It may not exceed the ordinary listing lifetime.
    """
    user = await lock_affiliation_user(session, principal.user_id)
    settings: Settings = request.app.state.settings
    location = await validate_help_publication(session, user, data, settings)
    await publication_quota(session, user.id, settings)
    assert user.city_id is not None  # noqa: S101 - ProfiledUser
    listing = Listing(
        author=user,
        author_id=user.id,
        author_dormitory_id=user.dormitory_id,
        kind="help",
        help_location=location,
        points_duration_minutes=data.points_duration_minutes,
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
        expires_at=data.actual_until,
    )
    data.apply_trust_threshold(listing)
    session.add(listing)
    await session.flush()
    record(session, listing, user.id, "published", None)
    await expiry_deadline(session, listing)
    return ListingOutput.model_validate(listing)


async def validate_help_publication(
    session: DbSession, user: User, data: HelpRequestInput, settings: Settings
) -> str | None:
    check_text(data.title, data.description, settings)
    await check_publish_access(session, user, data.visibility, data.audience)
    await check_category(session, data.category_id, kind="help")
    location = normalize_help_location(data.help_location, settings)
    check_help_deadline(data.actual_until, settings)
    return location


def check_help_deadline(until: datetime, settings: Settings) -> None:
    now = clock.now()
    if not now < until <= now + settings.listing_lifetime:
        raise ProblemError(HELP_DEADLINE_INVALID)


@router.post("/{listing_id}/publish-help-draft", response_model=ListingOutput)
async def publish_help_draft(
    listing_id: UUID,
    data: HelpDraftPublicationInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> ListingOutput | ProblemResponse:
    """Publish an owned private Help draft with its explicit relevance deadline."""
    listing = await session.scalar(
        select(Listing)
        .where(
            Listing.id == listing_id,
            Listing.author_id == principal.user_id,
            Listing.kind == "help",
        )
        .with_for_update(of=Listing)
    )
    if listing is None:
        raise ProblemError(NOT_FOUND)
    if listing.status != ListingStatus.DRAFT or listing.purged_at is not None:
        raise ProblemError(CONFLICT)
    if listing.version != data.version:
        return problem_response(
            request,
            STALE,
            params={"version": listing.version},
            current_version=listing.version,
        )
    from campus.modules.files import ordered_listing_photos  # noqa: PLC0415

    if not any(
        photo.owner_id == principal.user_id and photo.purpose == "listing_photo"
        for photo in await ordered_listing_photos(session, listing.id)
    ):
        raise ProblemError(CONFLICT)
    user = await lock_affiliation_user(session, principal.user_id)
    settings: Settings = request.app.state.settings
    location = await validate_help_publication(session, user, data, settings)
    check_expected_publish_area(user, data.visibility, data.expected_area_id)
    await publication_quota(session, user.id, settings)
    assert user.city_id is not None  # noqa: S101 - ProfiledUser
    city = await session.get(City, user.city_id)
    assert city is not None  # noqa: S101 - city foreign key
    # The quota lock may wait longer than the remaining relevance window.
    check_help_deadline(data.actual_until, settings)
    listing.title = data.title
    listing.description = data.description
    listing.help_location = location
    listing.points_duration_minutes = data.points_duration_minutes
    listing.visibility = data.visibility
    listing.audience = data.audience
    listing.city_id = user.city_id
    listing.city = city
    listing.author_dormitory_id = user.dormitory_id
    listing.faculty_id = (
        user.faculty_id if data.visibility == Visibility.FACULTY else None
    )
    listing.dormitory_id = (
        user.dormitory_id if data.visibility == Visibility.DORMITORY else None
    )
    listing.category_id = data.category_id
    listing.expires_at = data.actual_until
    data.apply_trust_threshold(listing)
    change_listing(session, listing, ListingStatus.ACTIVE, user.id, "published")
    await expiry_deadline(session, listing)
    await session.flush()
    return ListingOutput.model_validate(listing)


@router.post("/lost-and-found", status_code=201)
async def publish_lost_and_found(
    data: LostAndFoundInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> ListingOutput:
    """Publish a lost or found notice in the ordinary listings feed."""
    user = await lock_affiliation_user(session, principal.user_id)
    settings: Settings = request.app.state.settings
    await check_publish_access(session, user, data.visibility, data.audience)
    check_expected_publish_area(user, data.visibility, data.expected_area_id)
    place = data.place.strip()
    if (
        not place
        or "\x00" in place
        or len(place) > settings.listing_lost_found_place_max_length
    ):
        raise ProblemError(
            LOST_AND_FOUND_PLACE_INVALID,
            length=settings.listing_lost_found_place_max_length,
        )
    title, description = notice_text(data, place, settings)
    assert user.city_id is not None  # noqa: S101 - ProfiledUser
    city = await session.get(City, user.city_id)
    assert city is not None  # noqa: S101 - profile city foreign key
    now = clock.now()
    if data.occurred_on > now.astimezone(ZoneInfo(city.timezone)).date():
        raise ProblemError(LOST_AND_FOUND_DATE_INVALID)
    await publication_quota(session, user.id, settings)
    listing = Listing(
        author=user,
        author_id=user.id,
        author_dormitory_id=user.dormitory_id,
        kind=LOST_AND_FOUND_KIND,
        title=title,
        description=description,
        visibility=data.visibility,
        audience=data.audience,
        city=city,
        city_id=city.id,
        faculty_id=user.faculty_id if data.visibility == Visibility.FACULTY else None,
        dormitory_id=user.dormitory_id
        if data.visibility == Visibility.DORMITORY
        else None,
        status=ListingStatus.ACTIVE,
        expires_at=now + settings.listing_lifetime,
        lost_and_found=LostAndFound(
            direction=data.direction,
            category=data.category,
            document_type=data.document_type,
            place=place,
            occurred_on=data.occurred_on,
        ),
    )
    session.add(listing)
    await session.flush()
    if data.photo_ids:
        from campus.modules.files import replace_listing_photos  # noqa: PLC0415

        await replace_listing_photos(
            session, listing, user.id, data.photo_ids, settings
        )
    record(session, listing, user.id, "published", None)
    await expiry_deadline(session, listing)
    return ListingOutput.model_validate(listing)


@router.post("/exchanges", status_code=201)
async def publish_exchange(
    data: ExchangeInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> ListingOutput:
    """Publish an item to exchange: participants offer their own items."""
    user = await lock_affiliation_user(session, principal.user_id)
    settings: Settings = request.app.state.settings
    check_text(data.title, data.description, settings)
    terms = normalize_exchange_terms(data.exchange_terms, settings)
    await check_publish_access(
        session, user, data.visibility, data.audience, draft=data.draft
    )
    if data.category_id is not None or not data.draft:
        await check_category(session, data.category_id)
    if not data.draft:
        await publication_quota(session, user.id, settings)
    assert user.city_id is not None  # noqa: S101 - ProfiledUser
    listing = Listing(
        author=user,
        author_id=user.id,
        author_dormitory_id=user.dormitory_id,
        kind="exchange",
        title=data.title,
        description=data.description,
        exchange_terms=terms,
        visibility=data.visibility,
        audience=data.audience,
        city_id=user.city_id,
        city=await session.get(City, user.city_id),
        faculty_id=user.faculty_id if data.visibility == Visibility.FACULTY else None,
        dormitory_id=user.dormitory_id
        if data.visibility == Visibility.DORMITORY
        else None,
        status=ListingStatus.DRAFT if data.draft else ListingStatus.ACTIVE,
        category_id=data.category_id,
        expires_at=None if data.draft else clock.now() + settings.listing_lifetime,
    )
    data.apply_trust_threshold(listing)
    session.add(listing)
    await session.flush()
    session.add(Item(listing_id=listing.id, mode="exchange"))
    record(
        session, listing, user.id, "draft_created" if data.draft else "published", None
    )
    if not data.draft:
        await expiry_deadline(session, listing)
    return ListingOutput.model_validate(listing)


def _feed_mac(settings: Settings, snapshot: str, cursor: str) -> str:
    payload = f"{snapshot}\n{cursor}".encode()
    return hmac.new(cursor_key(settings), payload, hashlib.sha256).hexdigest()


def feed_cursor(settings: Settings, snapshot: datetime, cursor: str) -> str:
    """Wrap a page cursor with the snapshot, authenticated by HMAC."""
    snapshot_text = snapshot.isoformat()
    raw = json.dumps(
        [snapshot_text, cursor, _feed_mac(settings, snapshot_text, cursor)]
    ).encode()
    return base64.urlsafe_b64encode(raw).decode().rstrip("=")


def feed_snapshot(page: PageParams, settings: Settings) -> tuple[datetime, PageParams]:
    if page.cursor is None:
        return clock.now(), page
    try:
        raw = base64.urlsafe_b64decode(page.cursor + "=" * (-len(page.cursor) % 4))
        snapshot_text, cursor, mac = json.loads(raw)
        if not (
            isinstance(snapshot_text, str)
            and isinstance(cursor, str)
            and isinstance(mac, str)
        ):
            raise ValueError
        expected = _feed_mac(settings, snapshot_text, cursor)
        if not hmac.compare_digest(mac.encode(), expected.encode()):
            raise ValueError
        snapshot = datetime.fromisoformat(snapshot_text)
        if snapshot.utcoffset() is None or snapshot > clock.now():
            raise ValueError
        if clock.now() - snapshot > settings.feed_snapshot_ttl:
            raise ValueError
        return snapshot, PageParams(page.size, cursor)
    except ValueError, TypeError, binascii.Error, UnicodeDecodeError:
        raise ProblemError(INVALID_CURSOR) from None


@router.post("/skills", status_code=201)
async def publish_skill(
    data: SkillInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> ListingOutput:
    """Publish a permanent offer to teach or a request to learn a skill."""
    user = await lock_affiliation_user(session, principal.user_id)
    settings: Settings = request.app.state.settings
    check_text(data.title, data.description, settings)
    await check_publish_access(session, user, data.visibility, data.audience)
    await check_category(session, data.category_id)
    tags = normalize_skill_tags(data.tags, settings)
    await publication_quota(session, user.id, settings)
    assert user.city_id is not None  # noqa: S101 - ProfiledUser
    listing = Listing(
        author=user,
        author_id=user.id,
        author_dormitory_id=user.dormitory_id,
        kind="skill",
        points_duration_minutes=data.points_duration_minutes,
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
        expires_at=None,
        skill=Skill(
            direction=data.direction,
            tags=tags,
            preferred_format=data.preferred_format,
        ),
    )
    data.apply_trust_threshold(listing)
    session.add(listing)
    await session.flush()
    record(session, listing, user.id, "published", None)
    return ListingOutput.model_validate(listing)


@router.get("")
async def listing_feed(  # noqa: PLR0913, PLR0917 - independent feed filters
    request: Request,
    session: DbSession,
    principal: CurrentUser,
    page: PageQuery,
    area: Visibility = Visibility.CITY,
    kind: str | None = None,
    catalog: Annotated[
        ListingCatalog | None,
        Query(description="Items groups giveaways, exchanges and loans."),
    ] = None,
    category_id: UUID | None = None,
    dormitory_id: UUID | None = None,
    club_page_id: UUID | None = None,
    q: Annotated[
        str | None,
        Query(
            max_length=MAX_SEARCH_LENGTH,
            description=(
                "RU/EN hybrid search with full-text fallback. Blank returns no matches."
            ),
        ),
    ] = None,
) -> Page[ListingOutput]:
    """Visible pins first, then chronology; cursors bind filters and snapshot time.

    New records appear on refresh. Pin expiry during scrolling does not move
    records between pages; a fresh first page reflects current pin deadlines.
    A catalog narrows the visible feed; kind can narrow it to one type.
    Dormitory filters apply in city and faculty feeds without widening access.
    A cursor expires after CAMPUS_FEED_SNAPSHOT_TTL.
    With q, relevance replaces pin ordering. Search combines RU/EN full-text
    matches and listing embeddings when available. Blank searches return an empty page.
    """
    if q is not None:
        request.state.metrics_operation = "search"
    settings: Settings = request.app.state.settings
    user = await user_for(session, principal)
    snapshot, params = feed_snapshot(page, settings)
    access = await listing_access(session, user, member_only=principal.member_only)
    filters = ListingFeedFilters(
        area=area,
        kind=kind,
        catalog=catalog,
        category_id=category_id,
        dormitory_id=dormitory_id,
        q=q,
    )
    query = feed_scope(user, access, filters, snapshot)
    if club_page_id is not None:
        query = query.join(
            CommunityPage, CommunityPage.id == Listing.club_page_id
        ).where(
            Listing.club_page_id == club_page_id,
            CommunityPage.kind == PageKind.CLUB,
            CommunityPage.deleted_at.is_(None),
        )
    promoted: list[UUID] = []
    if q is not None:
        q = q.strip()
        query, params, promoted = await search_query(
            session,
            request.app.state.session_factory,
            query,
            settings,
            user.id,
            q,
            params,
            snapshot,
        )
    else:
        pinned = case((Listing.pinned_until > snapshot, 1), else_=0)
        # Selecting sort expressions avoids sqlakeyset's unique, uncached labels.
        query = query.add_columns(pinned.label("feed_pin")).order_by(
            pinned.desc(), Listing.created_at.desc(), Listing.id.desc()
        )
    context = json.dumps(
        [
            str(user.id),
            user.account_type,
            str(user.city_id),
            access.administrator,
            str(access.areas.get(AREA_KINDS[Visibility.FACULTY])),
            str(access.areas.get(AREA_KINDS[Visibility.DORMITORY])),
            area,
            kind,
            str(category_id),
            str(dormitory_id),
            snapshot.isoformat(),
            q,
            # Preserve existing cursor contexts when no catalog was selected.
            *([catalog] if catalog is not None else []),
            *([str(club_page_id)] if club_page_id is not None else []),
        ]
    )
    result = await paginate(
        session, query, params, ListingOutput, settings=settings, context=context
    )
    await attach_previews(session, settings, result.items)
    if result.next_page:
        result.next_page = feed_cursor(
            settings, snapshot, encode_search_cursor(promoted, result.next_page)
        )
    await mark_favorites(session, user.id, result.items)
    return result


async def mark_favorites(
    session: DbSession, user_id: UUID, items: Sequence[ListingOutput]
) -> None:
    if not items:
        return
    marked = set(
        await session.scalars(
            select(Favorite.listing_id).where(
                Favorite.user_id == user_id,
                Favorite.listing_id.in_([item.id for item in items]),
            )
        )
    )
    for item in items:
        item.favorite = item.id in marked


class CategoryOutput(BaseModel):
    id: UUID
    code: str
    name: str
    food_lifetime_minutes: int | None = None


class CategoryList(BaseModel):
    items: list[CategoryOutput]


@router.get("/categories")
async def categories(
    request: Request, response: Response, session: DbSession
) -> CategoryList:
    locale = request_locale(request)
    response.headers["Content-Language"] = locale
    response.headers["Vary"] = "Accept-Language"
    rows = await session.scalars(
        select(Category).order_by(Category.name_column(locale), Category.id)
    )
    settings: Settings = request.app.state.settings
    return CategoryList(
        items=[
            CategoryOutput(
                id=row.id,
                code=row.code,
                name=row.name_in(locale),
                food_lifetime_minutes=settings.food_lifetime_minutes
                if row.id == FOOD_CATEGORY_ID
                else None,
            )
            for row in rows
        ]
    )


def _newest_first[Q: Select[Any]](query: Q, entity: type[Entity]) -> Q:
    return sort_by(query, "-created_at", {"created_at": entity.created_at}, entity.id)


@router.get("/mine")
async def my_listings(
    request: Request,
    session: DbSession,
    principal: CurrentUser,
    page: PageQuery,
    status: Annotated[
        list[ListingStatus] | None,
        Query(description="Only these statuses; all of them by default."),
    ] = None,
) -> Page[ListingOutput]:
    """Own listings of every status: drafts, active, busy and the archive."""
    query = select(Listing).where(
        Listing.author_id == principal.user_id,
        or_(
            Listing.hidden_reason.is_distinct_from(DISCARDED_HELP_DRAFT),
            Listing.purged_at.is_(None),
        ),
    )
    if status:
        query = query.where(Listing.status.in_(status))
    result = await paginate(
        session,
        _newest_first(query, Listing),
        page,
        ListingOutput,
        settings=request.app.state.settings,
    )
    await attach_previews(session, request.app.state.settings, result.items)
    return result


@router.get("/reservations/mine")
async def my_reservations(
    request: Request,
    session: DbSession,
    principal: CurrentUser,
    page: PageQuery,
) -> Page[ParticipationOutput]:
    """Own participation in listings of every kind, with status and stage."""
    query = (
        select(Interaction)
        .options(joinedload(Interaction.listing))
        .where(Interaction.participant_id == principal.user_id)
    )
    return await paginate(
        session,
        _newest_first(query, Interaction),
        page,
        ParticipationOutput,
        settings=request.app.state.settings,
    )


@router.get("/favorites")
async def my_favorites(
    request: Request,
    session: DbSession,
    principal: CurrentUser,
    page: PageQuery,
    kind: Annotated[
        str | None, Query(description="Return only available listings of this kind.")
    ] = None,
) -> Page[FavoriteOutput]:
    """Recently bookmarked first; unavailable bookmarks appear without a kind filter.

    Filtered cursors are tied to the caller and kind. Unknown kinds match no listings.
    """
    user = await user_for(session, principal)
    access = await listing_access(session, user)
    # SQL three-valued logic can leave undated, non-permanent listings unknown.
    shown = and_(
        access.feed_scope(user), open_listing(clock.now()), unblocked_listing(user.id)
    ).is_(True)
    query = (
        select(Favorite)
        .join(Favorite.listing)
        .options(
            contains_eager(Favorite.listing), with_expression(Favorite.available, shown)
        )
        .where(Favorite.user_id == user.id)
    )
    if kind is not None:
        query = query.where(shown, Listing.kind == kind)
    rows = await paginate(
        session,
        sort_by(
            query,
            "-created_at",
            {"created_at": Favorite.created_at},
            Favorite.listing_id,
        ),
        page,
        FavoriteRow,
        settings=request.app.state.settings,
        context=json.dumps([str(user.id), kind]) if kind is not None else "",
    )
    items = [
        FavoriteOutput(
            listing_id=row.listing_id,
            created_at=row.created_at,
            available=row.available,
            listing=ListingOutput.model_validate(row.listing)
            if row.available
            else None,
        )
        for row in rows.items
    ]
    for item in items:
        if item.listing is not None:
            item.listing.favorite = True
    await attach_previews(
        session,
        request.app.state.settings,
        [item.listing for item in items if item.listing is not None],
    )
    return Page[FavoriteOutput](items=items, next_page=rows.next_page)


@router.put("/{listing_id}/favorite", status_code=204)
async def add_favorite(
    listing_id: UUID, session: DbSession, principal: CurrentUser
) -> None:
    """Repeating the request, even concurrently, keeps a single bookmark."""
    user = await user_for(session, principal)
    listing = await session.get(Listing, listing_id)
    if listing is None or not await visible(session, listing, user):
        raise ProblemError(NOT_FOUND)
    await session.execute(
        insert(Favorite)
        .values(user_id=user.id, listing_id=listing.id, created_at=clock.now())
        .on_conflict_do_nothing()
    )


@router.delete("/{listing_id}/favorite", status_code=204)
async def remove_favorite(
    listing_id: UUID, session: DbSession, principal: CurrentUser
) -> None:
    """Removal works for unavailable listings too and is a no-op if absent."""
    await session.execute(
        delete(Favorite).where(
            Favorite.user_id == principal.user_id, Favorite.listing_id == listing_id
        )
    )


async def attach_applicant_trust(
    session: DbSession,
    listing: Listing,
    items: Sequence[InteractionOutput],
    settings: Settings,
) -> None:
    from campus.modules.reputation import profile_reputation, trust_counters  # noqa: PLC0415

    summaries: dict[UUID, ApplicantTrust] = {}
    moment = clock.now()
    for item in items:
        if item.participant_id not in summaries:
            reputation = await profile_reputation(
                session, item.participant_id, settings
            )
            completed, no_shows = await trust_counters(
                session, item.participant_id, moment
            )
            summaries[item.participant_id] = ApplicantTrust(
                rating=reputation.rating,
                completed_interactions=completed,
                uncontested_no_shows=no_shows,
                meets_threshold=meets_trust_threshold(listing, completed, no_shows),
            )
        item.applicant_trust = summaries[item.participant_id]


@router.get("/{listing_id}/interactions")
async def listing_interactions(
    listing_id: UUID,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
    page: PageQuery,
) -> Page[InteractionOutput]:
    listing = await session.get(Listing, listing_id)
    if listing is None:
        raise ProblemError(NOT_FOUND)
    if listing.author_id != principal.user_id:
        raise ProblemError(FORBIDDEN)
    query = select(Interaction).where(Interaction.listing_id == listing_id)
    settings = request.app.state.settings
    result = await paginate(
        session,
        _newest_first(query, Interaction),
        page,
        InteractionOutput,
        settings=settings,
    )
    await attach_applicant_trust(session, listing, result.items, settings)
    return result


class PublicationInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str
    description: str
    visibility: Visibility
    city_id: UUID | None = None
    faculty_id: UUID | None = None
    dormitory_id: UUID | None = None
    pinned_until: Instant


class AdminPublicationInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str
    description: str
    visibility: Literal[Visibility.CITY, Visibility.UNIVERSITY]
    city_id: UUID
    pinned_until: Instant


class AdminPublicationEdit(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str
    description: str
    version: int = Field(ge=1)
    pinned_until: Instant | SkipJsonSchema[None] = None


class AdminPublicationOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    title: str
    description: str
    visibility: Literal[Visibility.CITY, Visibility.UNIVERSITY]
    city_id: UUID
    city_timezone: str
    pinned_until: Instant | None
    created_at: Instant
    version: int


def administration_publications() -> ColumnElement[bool]:
    return and_(
        Listing.kind == "publication", Listing.visibility.in_(ADMIN_PUBLICATION_SCOPES)
    )


@publication_admin_router.get("")
async def admin_list_publications(
    request: Request, session: DbSession, page: PageQuery
) -> Page[AdminPublicationOut]:
    """Current university and city announcements across all campuses."""
    query = select(Listing).where(
        administration_publications(), open_listing(clock.now())
    )
    return await paginate(
        session,
        _newest_first(query, Listing),
        page,
        AdminPublicationOut,
        settings=request.app.state.settings,
        context="administration.publications",
    )


@publication_admin_router.get("/{listing_id}", responses={404: {"model": Problem}})
async def admin_get_publication(
    listing_id: UUID, session: DbSession
) -> AdminPublicationOut:
    """Read a current administrative announcement and its edit version."""
    listing = await session.scalar(
        select(Listing).where(
            Listing.id == listing_id,
            administration_publications(),
            open_listing(clock.now()),
        )
    )
    if listing is None:
        raise ProblemError(NOT_FOUND)
    return AdminPublicationOut.model_validate(listing)


@router.post("/publications", status_code=201)
async def publish_publication(
    data: PublicationInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
    permissions: Permissions,
) -> ListingOutput:
    """Create an informational publication with no interactions or lifetime."""
    user = await lock_affiliation_user(session, principal.user_id)
    if data.visibility in ADMIN_PUBLICATION_SCOPES:
        permissions.require_role(Role.ADMINISTRATOR)
        if data.faculty_id is not None or data.dormitory_id is not None:
            raise ProblemError(INVALID_CONTENT)
        city_id = data.city_id or user.city_id
    else:
        permissions.require_scope(
            dormitory_id=data.dormitory_id, faculty_id=data.faculty_id
        )
        place: Dormitory | Faculty | None
        if data.visibility == Visibility.DORMITORY and data.dormitory_id:
            place = await session.get(Dormitory, data.dormitory_id)
        elif data.visibility == Visibility.FACULTY and data.faculty_id:
            place = await session.get(Faculty, data.faculty_id)
        else:
            place = None
        kind = AREA_KINDS[data.visibility]
        if (
            place is None
            or user.account_type != AccountType.STUDENT
            or (await confirmed_areas(session, user)).get(kind) != place.id
        ):
            raise ProblemError(FORBIDDEN)
        city_id = place.city_id
        if data.city_id is not None and data.city_id != city_id:
            raise ProblemError(INVALID_CONTENT)
    return ListingOutput.model_validate(
        await create_publication(
            session, user, city_id, data, request.app.state.settings
        )
    )


async def create_publication(
    session: AsyncSession,
    user: User,
    city_id: UUID | None,
    data: PublicationInput,
    settings: Settings,
) -> Listing:
    city = await session.get(City, city_id) if city_id else None
    if city is None:
        raise ProblemError(PUBLICATION_CITY_INVALID)
    check_pin_deadline(data.pinned_until)
    check_text(data.title, data.description, settings)
    await lock_publication_window(session)
    listing = Listing(
        author=user,
        city=city,
        author_id=user.id,
        city_id=city.id,
        author_dormitory_id=user.dormitory_id,
        kind="publication",
        title=data.title,
        description=data.description,
        visibility=data.visibility,
        audience=Audience.COMMUNITY,
        faculty_id=data.faculty_id,
        dormitory_id=data.dormitory_id,
        pinned_until=data.pinned_until,
        expires_at=None,
    )
    session.add(listing)
    await session.flush()
    session.add(Publication(id=listing.id, listing_id=listing.id))
    record(session, listing, user.id, "published", None)
    return listing


def check_pin_deadline(instant: datetime) -> None:
    if instant <= clock.now():
        raise ProblemError(PIN_DEADLINE_INVALID)


def publication_audit_state(listing: Listing) -> dict[str, Any]:
    return {
        "city_id": listing.city_id,
        "visibility": listing.visibility,
        "version": listing.version,
        "pinned_until": listing.pinned_until,
    }


@publication_admin_router.post("", status_code=201)
async def admin_publish_publication(
    data: AdminPublicationInput,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
) -> AdminPublicationOut:
    """Publish an informational announcement from a verified panel session."""
    user = await lock_affiliation_user(session, principal.user_id)
    listing = await create_publication(
        session,
        user,
        data.city_id,
        PublicationInput.model_validate(data.model_dump()),
        request.app.state.settings,
    )
    await record_action(
        session,
        actor_id=user.id,
        action="administration.publication.publish",
        object_type="listing",
        object_id=listing.id,
        after=publication_audit_state(listing),
    )
    return AdminPublicationOut.model_validate(listing)


@router.post("/{listing_id}/unpin")
async def unpin_publication(
    listing_id: UUID,
    session: DbSession,
    principal: ProfiledUser,
    permissions: Permissions,
) -> ListingOutput:
    """Remove only the pin; the publication remains in the feed."""
    listing = await locked(session, listing_id)
    if listing.author_id != principal.user_id:
        permissions.require_role(Role.ADMINISTRATOR)
    if listing.kind != "publication":
        raise ProblemError(CONFLICT)
    require_live(listing)
    listing.pinned_until = None
    listing.version += 1
    record(session, listing, principal.user_id, "unpinned", listing.status)
    await session.flush()
    return ListingOutput.model_validate(listing)


@router.get("/{listing_id}")
async def get_listing(
    listing_id: UUID,
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
) -> ListingOutput:
    user = await user_for(session, principal)
    result = ListingOutput.model_validate(
        await readable(session, listing_id, user, member_only=principal.member_only)
    )
    if result.kind == "help" and result.status == ListingStatus.DRAFT:
        response.headers["Cache-Control"] = "private, no-store"
    if result.kind == "help" and result.status == ListingStatus.BUSY:
        response.headers["Cache-Control"] = "private, no-store"
        selection = select(Interaction).where(
            Interaction.listing_id == listing_id,
            Interaction.status == InteractionStatus.ACCEPTED,
            Interaction.executor.is_(True),
        )
        if result.author_id != user.id:
            selection = selection.where(Interaction.participant_id == user.id)
        executor = await session.scalar(selection)
        if executor is not None:
            result.help_executor_name = executor.participant_name
    await attach_previews(session, request.app.state.settings, [result])
    await mark_favorites(session, user.id, [result])
    return result


@router.patch("/{listing_id}", response_model=ListingOutput)
async def edit_listing(  # noqa: PLR0913, PLR0917 - request dependencies
    listing_id: UUID,
    data: ListingEdit,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
    permissions: Permissions,
) -> ListingOutput | ProblemResponse:
    listing = await locked(session, listing_id)
    if listing.author_id != principal.user_id and not (
        listing.kind == "publication"
        and any(role.role == Role.ADMINISTRATOR for role in permissions.roles)
    ):
        raise ProblemError(FORBIDDEN)
    return await apply_listing_edit(listing, data, request, session, principal.user_id)


def check_listing_edit_text(
    listing: Listing, data: ListingEdit, settings: Settings
) -> None:
    if listing.is_document_notice:
        if (data.title, data.description) != (listing.title, listing.description):
            raise ProblemError(INVALID_CONTENT)
    else:
        check_text(data.title, data.description, settings)


async def apply_listing_edit(
    listing: Listing,
    data: ListingEdit,
    request: Request,
    session: AsyncSession,
    actor_id: UUID,
) -> ListingOutput | ProblemResponse:
    if listing.kind == "help" and listing.status == ListingStatus.DRAFT:
        raise ProblemError(CONFLICT)
    if listing.version != data.version:
        return problem_response(
            request,
            STALE,
            params={"version": listing.version},
            current_version=listing.version,
        )
    if listing.status != ListingStatus.DRAFT:
        require_live(listing)
    if data.category_id is not None:
        await check_category(session, data.category_id, kind=listing.kind)
        if listing.status != ListingStatus.DRAFT and listing.is_food != (
            data.category_id == FOOD_CATEGORY_ID
        ):
            raise ProblemError(INVALID_CATEGORY)
        listing.category_id = data.category_id
    if "pinned_until" in data.model_fields_set:
        if listing.kind != "publication":
            raise ProblemError(INVALID_CONTENT)
        if data.pinned_until is not None:
            check_pin_deadline(data.pinned_until)
        listing.pinned_until = data.pinned_until
    settings: Settings = request.app.state.settings
    check_listing_edit_text(listing, data, settings)
    if "exchange_terms" in data.model_fields_set:
        if listing.kind != "exchange":
            raise ProblemError(INVALID_CONTENT)
        listing.exchange_terms = normalize_exchange_terms(data.exchange_terms, settings)
    apply_service_details(listing, data, settings)
    if listing.kind != "publication":
        data.apply_trust_threshold(listing)
    elif (
        data.trust_min_completed is not None
        or data.trust_no_uncontested_no_shows is not None
    ):
        raise ProblemError(INVALID_CONTENT)
    listing.title, listing.description = data.title, data.description
    listing.version += 1
    record(session, listing, actor_id, "edited", listing.status)
    await session.flush()
    return ListingOutput.model_validate(listing)


@publication_admin_router.patch(
    "/{listing_id}",
    response_model=AdminPublicationOut,
    responses={404: {"model": Problem}, 409: {"model": Problem}},
)
async def admin_edit_publication(
    listing_id: UUID,
    data: AdminPublicationEdit,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
) -> AdminPublicationOut | ProblemResponse:
    """Edit a current administrative announcement with its observed version."""
    listing = await locked(session, listing_id)
    if (
        listing.kind != "publication"
        or listing.visibility not in ADMIN_PUBLICATION_SCOPES
        or listing.status == ListingStatus.DRAFT
    ):
        raise ProblemError(NOT_FOUND)
    if "pinned_until" in data.model_fields_set and data.pinned_until is None:
        raise ProblemError(PIN_DEADLINE_INVALID)
    before = publication_audit_state(listing)
    result = await apply_listing_edit(
        listing,
        ListingEdit.model_validate(data.model_dump(exclude_unset=True)),
        request,
        session,
        principal.user_id,
    )
    if isinstance(result, ProblemResponse):
        return result
    await record_action(
        session,
        actor_id=principal.user_id,
        action="administration.publication.edit",
        object_type="listing",
        object_id=listing.id,
        before=before,
        after=publication_audit_state(listing),
    )
    return AdminPublicationOut.model_validate(listing)


@router.get("/{listing_id}/cancellation", response_model_exclude_defaults=True)
async def listing_cancellation_preview(
    listing_id: UUID,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> ListingCancellationPreview:
    """Tell the author whether a cancellation needs a reason (#55)."""
    listing = await session.get(Listing, listing_id)
    if listing is None:
        raise ProblemError(NOT_FOUND)
    if listing.author_id != principal.user_id:
        raise ProblemError(FORBIDDEN)
    accepted = await accepted_interactions(session, listing.id)
    can_cancel = listing.status in (ListingStatus.ACTIVE, ListingStatus.BUSY) or (
        listing.status == ListingStatus.DRAFT and listing.kind != "help"
    )
    refunds_required = listing.kind == "purchase" and await purchase_has_marked_payment(
        session, listing.id
    )
    return ListingCancellationPreview(
        accepted_interactions=len(accepted),
        reason_required=bool(accepted) or refunds_required,
        refunds_required=refunds_required,
        can_cancel=can_cancel,
        reason_max_length=request.app.state.settings.listing_cancellation_reason_max_length,
    )


@router.get("/{listing_id}/interactions/{interaction_id}/cancellation")
async def interaction_cancellation_preview(
    listing_id: UUID,
    interaction_id: UUID,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
) -> InteractionCancellationPreview:
    """Warn a participant before a late cancellation; never mutate state."""
    listing = await session.get(Listing, listing_id)
    if listing is None:
        raise ProblemError(NOT_FOUND)
    interaction = await session.get(Interaction, interaction_id)
    if interaction is None or interaction.listing_id != listing.id:
        raise ProblemError(NOT_FOUND)
    if interaction.participant_id != principal.user_id:
        raise ProblemError(FORBIDDEN)
    allowed = interaction.status in (
        InteractionStatus.PENDING,
        InteractionStatus.ACCEPTED,
    )
    if interaction.status == InteractionStatus.PENDING:
        allowed = allowed and listing.status in (
            ListingStatus.ACTIVE,
            ListingStatus.BUSY,
        )
    return InteractionCancellationPreview(
        allowed=allowed,
        late=allowed
        and interaction.status == InteractionStatus.ACCEPTED
        and is_late_cancellation(listing, interaction, request.app.state.settings),
        requires_approval=interaction.status == InteractionStatus.ACCEPTED
        and listing.kind == "purchase"
        and listing.purchase_stage == PurchaseStage.FIXED
        and not purchase_price_withdrawal_open(
            listing, interaction, request.app.state.settings
        ),
        starts_at=interaction_start(listing, interaction),
        reason_max_length=request.app.state.settings.listing_cancellation_reason_max_length,
    )


@router.delete("/{listing_id}/help-draft", status_code=204)
async def discard_private_help_draft(
    listing_id: UUID, request: Request, session: DbSession, principal: ProfiledUser
) -> None:
    """Discard an owned Help draft without changing a published listing."""
    listing = await locked(session, listing_id)
    if listing.kind != "help" or listing.author_id != principal.user_id:
        raise ProblemError(NOT_FOUND)
    if listing.hidden_reason == DISCARDED_HELP_DRAFT and listing.purged_at is not None:
        return
    if listing.status != ListingStatus.DRAFT or listing.purged_at is not None:
        raise ProblemError(CONFLICT)
    from campus.modules.files import replace_listing_photos  # noqa: PLC0415

    await replace_listing_photos(
        session, listing, principal.user_id, [], request.app.state.settings
    )
    listing.status = ListingStatus.HIDDEN
    listing.hidden_reason = DISCARDED_HELP_DRAFT
    listing.purged_at = clock.now()
    listing.title = ""
    listing.description = ""
    listing.clear_service_details()
    listing.category_id = None
    listing.club_page_id = None
    listing.expires_at = None
    listing.version += 1
    append_event(
        session, listing, principal.user_id, "draft_discarded", ListingStatus.DRAFT
    )


@router.post("/{listing_id}/cancel")
async def cancel_listing(  # noqa: PLR0913, PLR0917 - route fields
    listing_id: UUID,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
    permissions: Permissions,
    data: CancelListingInput | None = None,
) -> ListingOutput:
    """Cancel with a reason when accepted interactions would be affected."""
    listing = await locked(session, listing_id)
    if listing.author_id != principal.user_id and not (
        listing.kind == "publication"
        and any(role.role == Role.ADMINISTRATOR for role in permissions.roles)
    ):
        raise ProblemError(FORBIDDEN)
    if listing.kind == "help" and listing.status == ListingStatus.DRAFT:
        raise ProblemError(CONFLICT)
    if listing.status != ListingStatus.DRAFT:
        require_live(listing)
    settings: Settings = request.app.state.settings
    accepted = await accepted_interactions(session, listing.id)
    refunds_required = listing.kind == "purchase" and await purchase_has_marked_payment(
        session, listing.id
    )
    reason = normalized_cancellation_reason(
        data.reason if data is not None else None,
        settings,
        required=bool(accepted) or refunds_required,
    )
    if listing.kind == "purchase":
        await cancel_purchase(
            session,
            listing,
            reason or "listing_cancelled",
            actor_id=principal.user_id,
            refunds_confirmed=data is not None and data.refunds_confirmed is True,
        )
    else:
        await cancel_listing_by_author(
            session, listing, principal.user_id, reason, settings
        )
    await session.flush()
    return ListingOutput.model_validate(listing)


@router.post("/{listing_id}/reservations", status_code=201)
async def reserve_giveaway(
    listing_id: UUID,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> InteractionOutput:
    """Book a single-item listing: a giveaway or a loan."""
    listing = await locked(session, listing_id)
    user = await user_for(session, principal)
    if (
        user.account_type == AccountType.EMPLOYEE
        and listing.audience == Audience.STUDENTS
    ):
        raise ProblemError(FORBIDDEN)
    if user.id == listing.author_id or user.account_type not in (
        AccountType.STUDENT,
        AccountType.EMPLOYEE,
    ):
        raise ProblemError(FORBIDDEN)
    await ensure_can_respond(session, user.id, listing.author_id)
    if not await visible(session, listing, user, read_only=False):
        raise ProblemError(NOT_FOUND)
    require_live(listing)
    if listing.status != ListingStatus.ACTIVE or listing.kind not in ITEM_KINDS:
        raise ProblemError(CONFLICT)
    # The queue's first member holds the released place until the timer ends.
    if await active_offer(session, listing.id) is not None:
        raise ProblemError(OFFER_PENDING)
    settings: Settings = request.app.state.settings
    retry = await rate_limit(
        session,
        user.id,
        "requested",
        settings.listing_response_limit,
        settings.listing_response_window,
    )
    if retry is not None:
        raise ProblemError(RATE_LIMIT, headers={"Retry-After": str(retry)})
    interaction = Interaction(
        listing_id=listing.id,
        participant_id=user.id,
        participant=user,
        response_due_at=author_response_due_at(listing, settings),
        meeting=None,
        options=[],
    )
    session.add(interaction)
    await session.flush()
    change_listing(session, listing, ListingStatus.BUSY, user.id, "reserved")
    record(session, listing, user.id, "requested", None, interaction)
    await schedule_author_response(session, listing, interaction)
    return InteractionOutput.model_validate(interaction)


@router.post("/{listing_id}/exchange-offers", status_code=201)
async def offer_exchange(
    listing_id: UUID,
    data: ExchangeOfferInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> InteractionOutput:
    """Offer an item for exchange; the author later chooses one offer."""
    listing = await locked(session, listing_id)
    user = await user_for(session, principal)
    check_participant(listing, user)
    await ensure_can_respond(session, user.id, listing.author_id)
    if not await visible(session, listing, user, read_only=False):
        raise ProblemError(NOT_FOUND)
    require_live(listing)
    if listing.kind != "exchange" or listing.status != ListingStatus.ACTIVE:
        raise ProblemError(CONFLICT)
    settings: Settings = request.app.state.settings
    description = data.description.strip()
    if not description or len(description) > settings.listing_description_max_length:
        raise ProblemError(INVALID_EXCHANGE_OFFER)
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
        raise ProblemError(EXCHANGE_OFFER_DUPLICATE)
    retry = await rate_limit(
        session,
        user.id,
        "requested",
        settings.listing_response_limit,
        settings.listing_response_window,
    )
    if retry is not None:
        raise ProblemError(RATE_LIMIT, headers={"Retry-After": str(retry)})
    interaction = Interaction(
        listing_id=listing.id,
        participant_id=user.id,
        participant=user,
        slot=None,
        offer_description=description,
        response_due_at=None,
        meeting=None,
        options=[],
    )
    session.add(interaction)
    await session.flush()
    listing.version += 1
    record(
        session,
        listing,
        user.id,
        "requested",
        None,
        interaction,
        details={"offer": description},
    )
    await session.flush()
    return InteractionOutput.model_validate(interaction)


@router.get("/{listing_id}/exchange-offers")
async def exchange_offers(
    listing_id: UUID,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
) -> ExchangeOfferList:
    """Every offer for the author; only the caller's own offer otherwise."""
    listing = await session.get(Listing, listing_id)
    if listing is None or listing.kind != "exchange":
        raise ProblemError(NOT_FOUND)
    query = select(Interaction).where(
        Interaction.listing_id == listing.id,
        Interaction.offer_description.is_not(None),
    )
    if principal.user_id != listing.author_id:
        query = query.where(Interaction.participant_id == principal.user_id)
    rows = await session.scalars(query.order_by(Interaction.created_at, Interaction.id))
    items = [InteractionOutput.model_validate(row) for row in rows]
    if principal.user_id == listing.author_id:
        await attach_applicant_trust(
            session, listing, items, request.app.state.settings
        )
    return ExchangeOfferList(items=items)


async def _submit_lesson(  # noqa: PLR0913 - submission context
    session: DbSession,
    listing: Listing,
    data: LessonInput,
    settings: Settings,
    *,
    actor_id: UUID,
    original: Interaction | None = None,
) -> InteractionOutput:
    """Submit a new or repeat lesson request after route-specific gates."""
    slots = lesson_slots(data, settings)
    retry = await rate_limit(
        session,
        actor_id,
        "requested",
        settings.listing_response_limit,
        settings.listing_response_window,
    )
    if retry is not None:
        raise ProblemError(RATE_LIMIT, headers={"Retry-After": str(retry)})
    participant_id = original.participant_id if original is not None else actor_id
    interaction = new_lesson(listing, participant_id, settings, actor_id)
    add_lesson_slots(interaction, slots, actor_id)
    session.add(interaction)
    await session.flush()
    listing.version += 1
    details: dict[str, Any] = {}
    if original is not None:
        details["source_interaction_id"] = str(original.id)
    details["options"] = lesson_details(slots)
    record(
        session,
        listing,
        actor_id,
        "requested",
        None,
        interaction,
        details=details,
    )
    await schedule_author_response(session, listing, interaction)
    await session.flush()
    return InteractionOutput.model_validate(interaction)


@router.post("/{listing_id}/lessons", status_code=201)
async def propose_lesson(
    listing_id: UUID,
    data: LessonInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> InteractionOutput:
    """Propose a lesson with its time options; the author answers in 24 hours."""
    listing = await locked(session, listing_id)
    user = await user_for(session, principal)
    check_participant(listing, user)
    await ensure_can_respond(session, user.id, listing.author_id)
    if not await visible(session, listing, user, read_only=False):
        raise ProblemError(NOT_FOUND)
    require_live(listing)
    if listing.kind != "skill" or listing.status != ListingStatus.ACTIVE:
        raise ProblemError(CONFLICT)
    settings: Settings = request.app.state.settings
    return await _submit_lesson(session, listing, data, settings, actor_id=user.id)


async def lesson_context(
    session: DbSession, listing_id: UUID, interaction_id: UUID
) -> tuple[Listing, Interaction]:
    listing = await locked(session, listing_id)
    interaction = await session.get(Interaction, interaction_id)
    if interaction is None or interaction.listing_id != listing.id:
        raise ProblemError(NOT_FOUND)
    return listing, interaction


@router.post(
    "/{listing_id}/interactions/{interaction_id}/lesson/accept",
)
async def accept_lesson(  # noqa: PLR0913, PLR0917 - request context
    listing_id: UUID,
    interaction_id: UUID,
    data: LessonAcceptInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> InteractionOutput:
    """The author selects one responder option; the responder accepts a counter."""
    listing, interaction = await lesson_context(session, listing_id, interaction_id)
    option = await session.get(LessonOption, data.option_id)
    if option is None or option.interaction_id != interaction.id:
        raise ProblemError(NOT_FOUND)
    await accept_lesson_option(
        session,
        listing,
        interaction,
        option,
        principal.user_id,
        request.app.state.settings,
    )
    return InteractionOutput.model_validate(interaction)


@router.post(
    "/{listing_id}/interactions/{interaction_id}/lesson/counter-proposals",
)
async def counter_propose_lesson(  # noqa: PLR0913, PLR0917 - request context
    listing_id: UUID,
    interaction_id: UUID,
    data: LessonSlotInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> InteractionOutput:
    """The author offers a time instead of selecting one of the options."""
    listing, interaction = await lesson_context(session, listing_id, interaction_id)
    await propose_lesson_counter(
        session,
        listing,
        interaction,
        principal.user_id,
        data.time,
        data.location,
        data.online,
        request.app.state.settings,
    )
    return InteractionOutput.model_validate(interaction)


@router.post(
    "/{listing_id}/interactions/{interaction_id}/repeat",
    status_code=201,
)
async def repeat_lesson(  # noqa: PLR0913, PLR0917 - request context
    listing_id: UUID,
    interaction_id: UUID,
    data: LessonInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> InteractionOutput:
    """Create the next lesson with the same participant and listing."""
    listing, original = await lesson_context(session, listing_id, interaction_id)
    if principal.user_id not in (listing.author_id, original.participant_id):
        raise ProblemError(FORBIDDEN)
    other_id = (
        original.participant_id
        if principal.user_id == listing.author_id
        else listing.author_id
    )
    await ensure_can_respond(session, principal.user_id, other_id)
    if listing.kind != "skill":
        raise ProblemError(CONFLICT)
    if original.status not in (
        InteractionStatus.ACCEPTED,
        InteractionStatus.COMPLETED,
    ):
        raise ProblemError(CONFLICT)
    require_live(listing)
    settings: Settings = request.app.state.settings
    return await _submit_lesson(
        session,
        listing,
        data,
        settings,
        actor_id=principal.user_id,
        original=original,
    )


@router.post("/{listing_id}/responses", status_code=201)
async def respond_to_help(
    listing_id: UUID,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> InteractionOutput:
    """Apply to a help request; several applications stay pending at once.

    The author later selects one of them. An application does not occupy
    the listing's single executor slot, so the listing stays active until
    the selection.
    """
    return await reserve_response(listing_id, request, session, principal, kind="help")


@router.post("/{listing_id}/lost-and-found/responses", status_code=201)
async def respond_to_lost_and_found(
    listing_id: UUID,
    data: LostAndFoundResponseInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> InteractionOutput:
    """Claim a found item with a private description or report finding a lost item."""
    return await reserve_response(
        listing_id,
        request,
        session,
        principal,
        kind=LOST_AND_FOUND_KIND,
        description=data.description,
    )


async def reserve_response(  # noqa: PLR0913 - shared route context and response fields
    listing_id: UUID,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
    *,
    kind: str,
    description: str | None = None,
) -> InteractionOutput:
    listing = await locked(session, listing_id)
    user = await user_for(session, principal)
    if (
        user.account_type == AccountType.EMPLOYEE
        and listing.audience == Audience.STUDENTS
    ):
        raise ProblemError(FORBIDDEN)
    if user.id == listing.author_id or user.account_type not in (
        AccountType.STUDENT,
        AccountType.EMPLOYEE,
    ):
        raise ProblemError(FORBIDDEN)
    await ensure_can_respond(session, user.id, listing.author_id)
    if not await visible(session, listing, user, read_only=False):
        raise ProblemError(NOT_FOUND)
    require_live(listing)
    if listing.kind != kind or listing.status != ListingStatus.ACTIVE:
        raise ProblemError(CONFLICT)
    already_applied = await session.scalar(
        select(Interaction.id).where(
            Interaction.listing_id == listing.id,
            Interaction.participant_id == user.id,
            Interaction.status.in_(
                (InteractionStatus.PENDING, InteractionStatus.ACCEPTED)
            ),
        )
    )
    if already_applied is not None:
        raise ProblemError(CONFLICT)
    settings: Settings = request.app.state.settings
    notice = listing.lost_and_found_details
    claim = None
    if notice is not None:
        if notice.direction == LostAndFoundDirection.FOUND:
            claim = (description or "").strip()
            if (
                not claim
                or "\x00" in claim
                or len(claim) > settings.listing_description_max_length
            ):
                raise ProblemError(
                    LOST_AND_FOUND_CLAIM_INVALID,
                    length=settings.listing_description_max_length,
                )
        elif description is not None:
            raise ProblemError(INVALID_CONTENT)
    retry = await rate_limit(
        session,
        user.id,
        "responded",
        settings.listing_response_limit,
        settings.listing_response_window,
    )
    if retry is not None:
        raise ProblemError(RATE_LIMIT, headers={"Retry-After": str(retry)})
    interaction = Interaction(
        listing_id=listing.id,
        participant_id=user.id,
        participant=user,
        slot=None,
        claim_description=claim,
        response_due_at=None,
        meeting=None,
        options=[],
    )
    session.add(interaction)
    await session.flush()
    listing.version += 1
    record(session, listing, user.id, "responded", None, interaction)
    return InteractionOutput.model_validate(interaction)


@router.post("/{listing_id}/interactions/{interaction_id}/transition")
async def transition_interaction(  # noqa: PLR0913, PLR0917 - route fields
    listing_id: UUID,
    interaction_id: UUID,
    data: TransitionInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> InteractionOutput:
    listing = await locked(session, listing_id)
    interaction = await session.get(Interaction, interaction_id)
    if interaction is None or interaction.listing_id != listing.id:
        raise ProblemError(NOT_FOUND)
    if principal.user_id not in (listing.author_id, interaction.participant_id):
        raise ProblemError(FORBIDDEN)
    await transition(
        session,
        listing,
        interaction,
        data.status,
        principal.user_id,
        settings=request.app.state.settings,
        reason=data.reason,
    )
    return InteractionOutput.model_validate(interaction)


@router.post("/{listing_id}/interactions/{interaction_id}/cancel")
async def cancel_my_listing_interaction(
    listing_id: UUID,
    interaction_id: UUID,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> InteractionOutput:
    """Cancel one's own giveaway or loan booking, event signup or help application."""
    listing = await locked(session, listing_id)
    interaction = await session.get(Interaction, interaction_id)
    if (
        interaction is None
        or interaction.listing_id != listing.id
        or interaction.participant_id != principal.user_id
    ):
        raise ProblemError(NOT_FOUND)
    if listing.kind not in {*ITEM_KINDS, *RESERVE_SELECTION_KINDS, *SIGNUP_KINDS}:
        raise ProblemError(CONFLICT)
    await transition(
        session,
        listing,
        interaction,
        InteractionStatus.CANCELLED,
        principal.user_id,
        settings=request.app.state.settings,
    )
    return InteractionOutput.model_validate(interaction)


async def no_meeting_context(
    session: DbSession,
    listing_id: UUID,
    interaction_id: UUID,
    actor_id: UUID,
    *,
    lock: bool,
) -> tuple[Listing, Interaction]:
    """Load the interaction, its listing and check that the actor participates."""
    listing = (
        await locked(session, listing_id)
        if lock
        else await session.get(Listing, listing_id)
    )
    if listing is None:
        raise ProblemError(NOT_FOUND)
    interaction = await session.get(Interaction, interaction_id)
    if interaction is None or interaction.listing_id != listing.id:
        raise ProblemError(NOT_FOUND)
    if actor_id not in (listing.author_id, interaction.participant_id):
        raise ProblemError(FORBIDDEN)
    return listing, interaction


def no_meeting_output(
    listing: Listing,
    interaction: Interaction,
    confirmations: list[NoMeetingConfirmation],
    actor_id: UUID,
) -> NoMeetingOutput:
    other_id = (
        interaction.participant_id
        if actor_id == listing.author_id
        else listing.author_id
    )
    confirmed = {item.participant_id for item in confirmations}
    agreed_at = (
        confirmations[0].agreed_at
        if confirmations
        else no_meeting_time(listing, interaction)
    )
    return NoMeetingOutput(
        listing_id=listing.id,
        interaction_id=interaction.id,
        status=InteractionStatus(interaction.status),
        agreed_at=agreed_at,
        confirmed_by_me=actor_id in confirmed,
        confirmed_by_other=other_id in confirmed,
        confirmations=[
            NoMeetingConfirmationOutput(
                participant_id=item.participant_id,
                confirmed_at=item.created_at,
            )
            for item in confirmations
        ],
        completed=interaction.status == InteractionStatus.COMPLETED,
        completed_at=interaction.completed_at,
        completion_method=(
            CompletionMethod(interaction.completion_method)
            if interaction.completion_method is not None
            else None
        ),
        rating_weight=interaction.completion_weight,
    )


@router.get("/{listing_id}/interactions/{interaction_id}/no-meeting")
async def no_meeting_state(
    listing_id: UUID,
    interaction_id: UUID,
    session: DbSession,
    principal: ProfiledUser,
) -> NoMeetingOutput:
    """Both consents and the result of a no-meeting completion."""
    listing, interaction = await no_meeting_context(
        session, listing_id, interaction_id, principal.user_id, lock=False
    )
    require_no_meeting(listing, interaction)
    return no_meeting_output(
        listing,
        interaction,
        await no_meeting_confirmations(session, interaction),
        principal.user_id,
    )


@router.post("/{listing_id}/interactions/{interaction_id}/no-meeting/confirmations")
async def confirm_without_meeting(
    listing_id: UUID,
    interaction_id: UUID,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> NoMeetingOutput:
    """Confirm the interaction without a meeting; the second consent completes it."""
    listing, interaction = await no_meeting_context(
        session, listing_id, interaction_id, principal.user_id, lock=True
    )
    confirmations = await confirm_no_meeting(
        session,
        listing,
        interaction,
        principal.user_id,
        settings=request.app.state.settings,
    )
    return no_meeting_output(listing, interaction, confirmations, principal.user_id)


def other_participant(
    listing: Listing, interaction: Interaction, actor_id: UUID
) -> UUID:
    """The participant who did not perform the meeting action."""
    if actor_id == listing.author_id:
        return interaction.participant_id
    return listing.author_id


async def meeting_context(
    session: DbSession, listing_id: UUID, interaction_id: UUID, actor_id: UUID
) -> tuple[Listing, Interaction]:
    """Lock the aggregate and check that ``actor_id`` may change its meeting."""
    listing = await locked(session, listing_id)
    interaction = await session.get(Interaction, interaction_id)
    if interaction is None or interaction.listing_id != listing.id:
        raise ProblemError(NOT_FOUND)
    if actor_id not in (listing.author_id, interaction.participant_id):
        raise ProblemError(FORBIDDEN)
    if interaction.status != InteractionStatus.ACCEPTED or listing.kind in {
        *SIGNUP_KINDS,
        "purchase",
    }:
        raise ProblemError(MEETING_STATE)
    return listing, interaction


@router.post("/{listing_id}/interactions/{interaction_id}/meeting/proposals")
async def propose_meeting(  # noqa: PLR0913, PLR0917 - request context
    listing_id: UUID,
    interaction_id: UUID,
    data: MeetingProposalInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> MeetingOutput:
    """Propose a time and place; a counter-proposal replaces the pending one."""
    listing, interaction = await meeting_context(
        session, listing_id, interaction_id, principal.user_id
    )
    settings: Settings = request.app.state.settings
    location = validate_meeting(
        data.time, data.location, settings, food_deadline=listing.food_deadline
    )
    meeting = interaction.meeting
    if meeting is None:
        meeting = Meeting(interaction_id=interaction.id, version=1)
        interaction.meeting = meeting
        session.add(meeting)
    else:
        meeting.version += 1
    meeting.proposed_at = data.time
    meeting.proposed_location = location
    meeting.proposed_by_id = principal.user_id
    time = data.time.isoformat()
    record_meeting(
        session,
        listing,
        interaction,
        principal.user_id,
        "meeting_proposed",
        {"time": time, "location": location},
    )
    await session.flush()
    notify(
        session,
        {other_participant(listing, interaction, principal.user_id)},
        "listing.meeting.proposed",
        {
            "listing_id": str(listing.id),
            "interaction_id": str(interaction.id),
            "time": time,
            "location": location,
            "version": meeting.version,
        },
        message=MEETING_PROPOSED,
    )
    return MeetingOutput.model_validate(meeting)


@router.post(
    "/{listing_id}/interactions/{interaction_id}/meeting/accept",
    response_model=MeetingOutput,
)
async def accept_meeting(  # noqa: PLR0913, PLR0917 - request context
    listing_id: UUID,
    interaction_id: UUID,
    data: MeetingAcceptInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> MeetingOutput | ProblemResponse:
    """Accept the current proposal; a stale one is rejected with 409."""
    listing, interaction = await meeting_context(
        session, listing_id, interaction_id, principal.user_id
    )
    meeting = interaction.meeting
    if meeting is None:
        raise ProblemError(MEETING_STATE)
    if meeting.version != data.version:
        return problem_response(
            request,
            MEETING_STALE,
            params={"version": meeting.version},
            current_version=meeting.version,
        )
    proposed_at = meeting.proposed_at
    proposed_location = meeting.proposed_location
    proposed_by_id = meeting.proposed_by_id
    if proposed_at is None or proposed_location is None or proposed_by_id is None:
        raise ProblemError(MEETING_STATE)
    settings: Settings = request.app.state.settings
    location = validate_meeting(
        proposed_at, proposed_location, settings, food_deadline=listing.food_deadline
    )
    previous_at = meeting.scheduled_at
    previous_location = meeting.location
    if previous_at is not None and (
        previous_at != proposed_at or previous_location != location
    ):
        mark_conditions_changed(interaction, proposed_by_id)
    scheduled_at = proposed_at.isoformat()
    meeting.scheduled_at = proposed_at
    meeting.location = location
    meeting.scheduled_by_id = proposed_by_id
    meeting.proposed_at = None
    meeting.proposed_location = None
    meeting.proposed_by_id = None
    meeting.version += 1
    details: dict[str, Any] = {"time": scheduled_at, "location": location}
    if previous_at is None:
        action, notification_type, message = (
            "meeting_scheduled",
            "listing.meeting.scheduled",
            MEETING_SCHEDULED,
        )
    else:
        action, notification_type, message = (
            "meeting_rescheduled",
            "listing.meeting.rescheduled",
            MEETING_RESCHEDULED,
        )
        details["previous_time"] = previous_at.isoformat()
        details["previous_location"] = previous_location
    record_meeting(
        session,
        listing,
        interaction,
        principal.user_id,
        action,
        details,
    )
    await extend_reservation(session, listing, interaction, proposed_at)
    await schedule_meeting_reminders(session, settings, listing, interaction, meeting)
    await session.flush()
    notify(
        session,
        {other_participant(listing, interaction, principal.user_id)},
        notification_type,
        {
            "listing_id": str(listing.id),
            "interaction_id": str(interaction.id),
            **details,
            "version": meeting.version,
        },
        message=message,
    )
    return MeetingOutput.model_validate(meeting)


async def _event_page(
    session: DbSession,
    query: Select[ListingEvent],
    page: PageParams,
    settings: Settings,
) -> Page[EventOutput]:
    """History pages are always ordered oldest first."""
    query = sort_by(
        query, "created_at", {"created_at": ListingEvent.created_at}, ListingEvent.id
    )
    return await paginate(session, query, page, EventOutput, settings=settings)


@router.get("/{listing_id}/events")
async def listing_events(
    listing_id: UUID,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
    page: PageQuery,
) -> Page[EventOutput]:
    """History is private to the author and participants."""
    listing = await session.get(Listing, listing_id)
    if listing is None:
        raise ProblemError(NOT_FOUND)
    participant = await session.scalar(
        select(Interaction.id).where(
            Interaction.listing_id == listing.id,
            Interaction.participant_id == principal.user_id,
        )
    )
    if listing.author_id != principal.user_id and participant is None:
        raise ProblemError(FORBIDDEN)
    query = select(ListingEvent).where(ListingEvent.listing_id == listing_id)
    if listing.author_id != principal.user_id:
        own_interactions = select(Interaction.id).where(
            Interaction.listing_id == listing.id,
            Interaction.participant_id == principal.user_id,
        )
        own_entries = select(WaitlistEntry.id).where(
            WaitlistEntry.listing_id == listing.id,
            WaitlistEntry.participant_id == principal.user_id,
        )
        query = query.where(
            or_(
                and_(
                    ListingEvent.interaction_id.is_(None),
                    ListingEvent.waitlist_entry_id.is_(None),
                ),
                ListingEvent.interaction_id.in_(own_interactions),
                ListingEvent.waitlist_entry_id.in_(own_entries),
            )
        )
    return await _event_page(session, query, page, request.app.state.settings)


async def check_category(
    session: DbSession, category_id: UUID | None, *, kind: str | None = None
) -> None:
    if (
        category_id is None
        or (category_id == FOOD_CATEGORY_ID and kind != "giveaway")
        or await session.get(Category, category_id) is None
    ):
        raise ProblemError(INVALID_CATEGORY)


FOOD_EXPIRY_INVALID = ProblemType(
    "food_expiry_invalid",
    422,
    N_("Invalid food availability deadline"),
    N_("Choose a future deadline within the configured food lifetime."),
)


def publication_expiry(
    category_id: UUID | None, food_expires_at: datetime | None, settings: Settings
) -> datetime:
    now = clock.now()
    if category_id != FOOD_CATEGORY_ID:
        if food_expires_at is not None:
            raise ProblemError(INVALID_CATEGORY)
        return now + settings.listing_lifetime
    limit = now + timedelta(minutes=settings.food_lifetime_minutes)
    if food_expires_at is None:
        return limit
    if not now < food_expires_at <= limit:
        raise ProblemError(FOOD_EXPIRY_INVALID)
    return food_expires_at


async def publication_quota(
    session: DbSession, user_id: UUID, settings: Settings
) -> None:
    await lock_publication_window(session)
    retry = await rate_limit(
        session,
        user_id,
        "published",
        settings.listing_publication_limit,
        settings.listing_publication_window,
    )
    if retry is not None:
        raise ProblemError(RATE_LIMIT, headers={"Retry-After": str(retry)})


async def expiry_deadline(session: DbSession, listing: Listing) -> None:
    assert listing.expires_at is not None  # noqa: S101 - published listing
    await schedule_deadline(
        session,
        "listing.expire",
        listing.expires_at,
        {"listing_id": str(listing.id)},
        key=f"listing:{listing.id}",
    )


@router.post("/{listing_id}/publish")
async def publish_listing(
    listing_id: UUID,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
    data: FoodPublicationInput | None = None,
) -> ListingOutput:
    listing = await locked(session, listing_id)
    if listing.author_id != principal.user_id:
        raise ProblemError(FORBIDDEN)
    if listing.kind in PERMANENT_KINDS:
        raise ProblemError(CONFLICT)
    if listing.kind == "help" and listing.status == ListingStatus.DRAFT:
        raise ProblemError(CONFLICT)
    if (
        listing.status not in (ListingStatus.DRAFT, ListingStatus.EXPIRED)
        or listing.purged_at is not None
    ):
        raise ProblemError(CONFLICT)
    user = await lock_affiliation_user(session, principal.user_id)
    await check_publish_access(
        session, user, Visibility(listing.visibility), Audience(listing.audience)
    )
    if listing.club_page_id is not None:
        await require_club_editor(session, listing.club_page_id, user.id)
    settings: Settings = request.app.state.settings
    await check_category(session, listing.category_id, kind=listing.kind)
    if not listing.is_document_notice:
        check_text(listing.title, listing.description, settings)
    await publication_quota(session, user.id, settings)
    # Snapshot the current profile when publishing/re-publishing.
    assert user.city_id is not None  # noqa: S101 - ProfiledUser
    listing.author_dormitory_id = user.dormitory_id
    listing.city_id = user.city_id
    city = await session.get(City, user.city_id)
    assert city is not None  # noqa: S101 - the profile has a city foreign key
    listing.city = city
    listing.faculty_id = (
        user.faculty_id if listing.visibility == Visibility.FACULTY else None
    )
    listing.dormitory_id = (
        user.dormitory_id if listing.visibility == Visibility.DORMITORY else None
    )
    # A still accepted single-item interaction keeps the republished item occupied.
    occupied = await session.scalar(
        select(Interaction.id).where(
            Interaction.listing_id == listing.id,
            Interaction.status == InteractionStatus.ACCEPTED,
        )
    )
    listing.expires_at = publication_expiry(
        listing.category_id, data.food_expires_at if data else None, settings
    )
    change_listing(
        session,
        listing,
        ListingStatus.BUSY if occupied else ListingStatus.ACTIVE,
        user.id,
        "published",
    )
    await expiry_deadline(session, listing)
    await session.flush()
    return ListingOutput.model_validate(listing)


@router.post("/{listing_id}/extend")
async def extend_listing(
    listing_id: UUID, request: Request, session: DbSession, principal: ProfiledUser
) -> ListingOutput:
    listing = await locked(session, listing_id)
    if listing.author_id != principal.user_id:
        raise ProblemError(FORBIDDEN)
    if listing.kind in PERMANENT_KINDS or listing.is_food:
        raise ProblemError(CONFLICT)
    require_live(listing)
    listing.expires_at = clock.now() + request.app.state.settings.listing_lifetime
    listing.version += 1
    record(session, listing, principal.user_id, "extended", listing.status)
    await expiry_deadline(session, listing)
    await session.flush()
    return ListingOutput.model_validate(listing)


@router.get("/{listing_id}/interactions/{interaction_id}/events")
async def interaction_events(  # noqa: PLR0913, PLR0917 - request dependencies
    listing_id: UUID,
    interaction_id: UUID,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
    page: PageQuery,
) -> Page[EventOutput]:
    listing = await session.get(Listing, listing_id)
    interaction = await session.get(Interaction, interaction_id)
    if listing is None or interaction is None or interaction.listing_id != listing_id:
        raise ProblemError(NOT_FOUND)
    if principal.user_id not in (listing.author_id, interaction.participant_id):
        raise ProblemError(FORBIDDEN)
    query = select(ListingEvent).where(ListingEvent.interaction_id == interaction_id)
    return await _event_page(session, query, page, request.app.state.settings)


class WaitlistJoinInput(BaseModel):
    """A purchase queue position holds the units the member wants."""

    model_config = ConfigDict(extra="forbid")
    units: int | None = Field(default=None, ge=1)


def check_participant(listing: Listing, user: User) -> None:
    """Reject the author and roles that cannot respond to this audience."""
    if user.id == listing.author_id:
        raise ProblemError(FORBIDDEN)
    if user.account_type not in (AccountType.STUDENT, AccountType.EMPLOYEE):
        raise ProblemError(FORBIDDEN)
    if (
        user.account_type == AccountType.EMPLOYEE
        and listing.audience == Audience.STUDENTS
    ):
        raise ProblemError(FORBIDDEN)


@router.post("/{listing_id}/waitlist", status_code=201)
async def join_listing_waitlist(
    listing_id: UUID,
    session: DbSession,
    principal: ProfiledUser,
    data: WaitlistJoinInput | None = None,
) -> WaitlistEntryOutput:
    """Take the last place of the queue; only occupied listings have one."""
    listing = await locked(session, listing_id)
    user = await user_for(session, principal)
    check_participant(listing, user)
    await ensure_can_respond(session, user.id, listing.author_id)
    if not await visible(session, listing, user, read_only=False):
        raise ProblemError(NOT_FOUND)
    require_live(listing)
    if listing.status not in (ListingStatus.ACTIVE, ListingStatus.BUSY):
        raise ProblemError(CONFLICT)
    entry = await join_waitlist(
        session, listing, user, units=data.units if data is not None else None
    )
    await session.flush()
    return await own_waitlist_output(session, entry)


@router.get("/{listing_id}/waitlist/me")
async def my_waitlist_entry(
    listing_id: UUID, session: DbSession, principal: CurrentUser
) -> WaitlistEntryOutput:
    entry = await active_waitlist(session, listing_id, principal.user_id)
    if entry is None:
        raise ProblemError(NOT_FOUND)
    return await own_waitlist_output(session, entry)


@router.get("/{listing_id}/waitlist/entries/{entry_id}")
async def my_waitlist_entry_by_id(
    listing_id: UUID, entry_id: UUID, session: DbSession, principal: CurrentUser
) -> WaitlistEntryOutput:
    """Read the caller's own queue entry, including its final state."""
    entry = await session.scalar(
        select(WaitlistEntry).where(
            WaitlistEntry.id == entry_id,
            WaitlistEntry.listing_id == listing_id,
            WaitlistEntry.participant_id == principal.user_id,
        )
    )
    if entry is None:
        raise ProblemError(NOT_FOUND)
    return await own_waitlist_output(session, entry)


@router.get("/{listing_id}/waitlist")
async def listing_waitlist(
    listing_id: UUID, session: DbSession, principal: CurrentUser
) -> WaitlistQueue:
    """The active queue, visible to the author of the listing."""
    listing = await session.get(Listing, listing_id)
    if listing is None:
        raise ProblemError(NOT_FOUND)
    if listing.author_id != principal.user_id:
        raise ProblemError(FORBIDDEN)
    entries = list(
        await session.scalars(
            select(WaitlistEntry)
            .where(
                WaitlistEntry.listing_id == listing_id,
                WaitlistEntry.status.in_(
                    (WaitlistStatus.WAITING, WaitlistStatus.OFFERED)
                ),
            )
            .order_by(WaitlistEntry.created_at, WaitlistEntry.id)
        )
    )
    return WaitlistQueue(
        items=[
            waitlist_output(entry, position)
            for position, entry in enumerate(entries, start=1)
        ]
    )


@router.get("/waitlist/mine")
async def my_waitlist(
    request: Request, session: DbSession, principal: CurrentUser, page: PageQuery
) -> Page[WaitlistEntryOutput]:
    query = select(WaitlistEntry).where(
        WaitlistEntry.participant_id == principal.user_id
    )
    result = await paginate(
        session,
        _newest_first(query, WaitlistEntry),
        page,
        WaitlistEntryOutput,
        settings=request.app.state.settings,
    )
    for item in result.items:
        entry = await session.get(WaitlistEntry, item.id)
        assert entry is not None  # noqa: S101 - just read from the page
        item.position = await waitlist_position(session, entry)
        item.offer_revision = offer_revision(entry)
    return result


@router.delete("/{listing_id}/waitlist", status_code=204)
async def leave_listing_waitlist(
    listing_id: UUID,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> Response:
    listing = await locked(session, listing_id)
    user = await user_for(session, principal)
    offer_timeout, open_all_before = offer_timing(request.app.state.settings)
    await leave_waitlist(
        session,
        listing,
        user,
        offer_timeout=offer_timeout,
        open_all_before=open_all_before,
    )
    await session.flush()
    return Response(status_code=204)


class WaitlistOfferReply(BaseModel):
    entry_id: UUID
    offer_revision: str


@router.post("/{listing_id}/waitlist/offer/accept", status_code=201)
async def accept_place_offer(
    listing_id: UUID,
    data: WaitlistOfferReply,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> InteractionOutput:
    """Confirming an offer creates the usual pending application."""
    listing = await locked(session, listing_id)
    user = await user_for(session, principal)
    check_participant(listing, user)
    await ensure_can_respond(session, user.id, listing.author_id)
    entry = await require_current_offer(
        session, listing, user, data.entry_id, data.offer_revision
    )
    interaction = await claim_offer(
        session, listing, user, request.app.state.settings, entry=entry
    )
    return InteractionOutput.model_validate(interaction)


@router.post("/{listing_id}/waitlist/offer/decline")
async def decline_place_offer(
    listing_id: UUID,
    data: WaitlistOfferReply,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> WaitlistEntryOutput:
    listing = await locked(session, listing_id)
    user = await user_for(session, principal)
    offer_timeout, open_all_before = offer_timing(request.app.state.settings)
    entry = await require_current_offer(
        session, listing, user, data.entry_id, data.offer_revision
    )
    await decline_offer(
        session,
        listing,
        entry,
        offer_timeout=offer_timeout,
        open_all_before=open_all_before,
    )
    await session.flush()
    return waitlist_output(entry, None)
