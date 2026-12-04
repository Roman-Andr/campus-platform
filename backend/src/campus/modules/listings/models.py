"""Shared listing, type-specific item and interaction persistence."""

from __future__ import annotations

from datetime import date, datetime
from decimal import Decimal
from enum import StrEnum
from typing import Any
from uuid import UUID

from sqlalchemy import (
    CheckConstraint,
    Computed,
    ForeignKey,
    Index,
    Integer,
    LargeBinary,
    String,
    Text,
    UniqueConstraint,
    inspect,
    text,
)
from sqlalchemy.dialects.postgresql import JSONB, TSVECTOR
from sqlalchemy.orm import Mapped, mapped_column, query_expression, relationship

from campus.core import clock
from campus.core.db import Base, Entity, LocalizedName
from campus.modules.identity import User
from campus.modules.university import City, ReferenceVersion


class CalendarFeed(Base):
    """The current subscription credential for an account."""

    __tablename__ = "listing_calendar_feed"

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), primary_key=True
    )
    token_digest: Mapped[bytes] = mapped_column(LargeBinary(32), unique=True)
    generation: Mapped[UUID]


class SavedSearch(Entity):
    """A private feed subscription and its last processed publication window."""

    __tablename__ = "listing_saved_search"

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), index=True
    )
    name: Mapped[str] = mapped_column(String(120))
    filters: Mapped[dict[str, Any]] = mapped_column(JSONB)
    member_only: Mapped[bool]
    last_checked_at: Mapped[datetime] = mapped_column(index=True)


class ListingStatus(StrEnum):
    DRAFT = "draft"
    COMPLETED = "completed"
    HIDDEN = "hidden"
    ACTIVE = "active"
    BUSY = "busy"
    CANCELLED = "cancelled"
    EXPIRED = "expired"


RIDE_KIND = "ride"
SIGNUP_KINDS = frozenset({"event", RIDE_KIND})

# These kinds do not use the generic publication lifetime.
PERMANENT_KINDS = frozenset({"publication", "skill", *SIGNUP_KINDS})


LOST_AND_FOUND_KIND = "lost_and_found"


class LostAndFoundDirection(StrEnum):
    LOST = "lost"
    FOUND = "found"


class LostAndFoundCategory(StrEnum):
    ITEM = "item"
    DOCUMENT = "document"


class LostAndFoundDocument(StrEnum):
    STUDENT_ID = "student_id"
    ACCESS_CARD = "pass"
    PASSPORT = "passport"
    OTHER = "other"


class SkillDirection(StrEnum):
    """Whether the author can teach a skill or wants to learn it."""

    TEACH = "teach"
    LEARN = "learn"


class SkillFormat(StrEnum):
    """The author's preference for future lessons."""

    IN_PERSON = "in_person"
    ONLINE = "online"
    ANY = "any"


class InteractionStatus(StrEnum):
    COMPLETED = "completed"
    NO_SHOW = "no_show"
    PENDING = "pending"
    ACCEPTED = "accepted"
    REJECTED = "rejected"
    CANCELLED = "cancelled"


class MeetingStatus(StrEnum):
    """The current proposal of a meeting: pending or already in force."""

    PROPOSED = "proposed"
    SCHEDULED = "scheduled"


class CompletionMethod(StrEnum):
    """How an accepted interaction reached the completed status.

    ``moderator`` is a dispute decision (#94): the participants did not
    confirm a meeting, but the moderator found that the interaction took
    place. Its review weight is the "without a meeting" one.
    """

    QR = "qr"
    NO_MEETING = "no_meeting"
    MODERATOR = "moderator"


class CancellationActor(StrEnum):
    """Who ended an interaction: its author, participant or the server."""

    AUTHOR = "author"
    PARTICIPANT = "participant"
    SYSTEM = "system"


class AttendanceMode(StrEnum):
    """How participants of an event are marked as present.

    ``SELF`` lets a registered participant scan the organiser's rotating
    code; ``SCAN`` lets the organiser scan a participant's personal code.
    """

    SELF = "self"
    SCAN = "scan"


class Visibility(StrEnum):
    UNIVERSITY = "university"
    CITY = "city"
    FACULTY = "faculty"
    DORMITORY = "dormitory"


class Audience(StrEnum):
    STUDENTS = "students"
    COMMUNITY = "community"


class PurchaseStage(StrEnum):
    """Stages of a group purchase owned by the listing aggregate."""

    COLLECTING = "collecting"
    FIXED = "fixed"
    CANCELLED = "cancelled"


PURCHASE_PAID = "paid"


class PaymentClaimStatus(StrEnum):
    """Two-sided payment mark of a fixed purchase share.

    A participant claims "I paid"; the organiser confirms or rejects it.
    A claim without an answer for the configured wait becomes disputable
    and is suspended while the moderator decides (#94).
    """

    CLAIMED = "claimed"
    DISPUTED = "disputed"
    CONFIRMED = "confirmed"
    REJECTED = "rejected"


class LoanStage(StrEnum):
    """Accepted stages of a loan: the item is handed over, then returned.

    The handover is the only stage inside "accepted"; the return completes
    the interaction, so it has no stage row of its own.
    """

    ISSUED = "issued"


FOOD_CATEGORY_ID = UUID("b2161bc5-e184-4d5f-8f90-6f49f21d2ef5")


class Category(ReferenceVersion, LocalizedName, Entity):
    """Stable localized listing categories, managed by the reference API."""

    __tablename__ = "listing_category"
    code: Mapped[str] = mapped_column(String(64), unique=True)


class Listing(Entity):
    """Common aggregate root; other scenarios add their own detail table.

    Mutations lock this row first, including interaction mutations. A
    version covers the entire aggregate, not just the editable text.
    Visibility is a snapshot of the author's area at publication time.
    """

    __tablename__ = "listing"
    __table_args__ = (
        CheckConstraint(
            f"category_id <> '{FOOD_CATEGORY_ID}' OR kind = 'giveaway'",
            name="food_category_kind",
        ),
        CheckConstraint(
            "points_duration_minutes IS NULL OR (kind IN ('help', 'skill') "
            "AND points_duration_minutes > 0 AND points_duration_minutes % 30 = 0)",
            name="points_duration",
        ),
        CheckConstraint(
            "kind = 'exchange' OR exchange_terms IS NULL", name="exchange_terms_kind"
        ),
        CheckConstraint(
            "event_registered >= 0 AND (event_capacity IS NULL OR "
            "event_registered <= event_capacity)",
            name="event_count",
        ),
        CheckConstraint(
            "kind NOT IN ('event', 'ride') OR (event_starts_at IS NOT NULL AND "
            "event_ends_at IS NOT NULL AND event_ends_at > event_starts_at "
            "AND event_location IS NOT NULL "
            "AND event_capacity IS NOT NULL AND event_capacity > 0)",
            name="event_details",
        ),
        CheckConstraint(
            "(kind IN ('event', 'ride') AND event_attendance_mode IN "
            "('self', 'scan')) OR "
            "(kind NOT IN ('event', 'ride') AND event_attendance_mode IS NULL)",
            name="event_attendance_mode",
        ),
        CheckConstraint(
            "kind != 'purchase' OR (purchase_unit_price IS NOT NULL "
            "AND purchase_unit_price > 0 AND purchase_min_units IS NOT NULL "
            "AND purchase_min_units >= 1 AND purchase_max_units IS NOT NULL "
            "AND purchase_max_units >= purchase_min_units "
            "AND purchase_collection_deadline IS NOT NULL "
            "AND purchase_stage IN ('collecting','fixed','cancelled') "
            "AND (purchase_stage != 'fixed' OR purchase_fixed_units IS NOT NULL))",
            name="purchase_details",
        ),
        CheckConstraint(
            "purchase_taken_units >= 0 AND (purchase_max_units IS NULL "
            "OR purchase_taken_units <= purchase_max_units)",
            name="purchase_units",
        ),
        CheckConstraint(
            "kind = 'purchase' OR (purchase_unit_price IS NULL "
            "AND purchase_min_units IS NULL AND purchase_max_units IS NULL "
            "AND purchase_collection_deadline IS NULL AND purchase_stage IS NULL "
            "AND purchase_fixed_units IS NULL AND purchase_taken_units = 0)",
            name="purchase_absent",
        ),
        CheckConstraint(
            "(purchase_pickup_at IS NULL AND purchase_pickup_location IS NULL) OR "
            "(kind = 'purchase' AND purchase_pickup_at IS NOT NULL "
            "AND purchase_pickup_location IS NOT NULL)",
            name="purchase_pickup_complete",
        ),
        CheckConstraint("version >= 1", name="version_positive"),
        CheckConstraint("trust_min_completed >= 0", name="trust_min_completed"),
        CheckConstraint(
            "status IN ('draft','active','busy','completed',"
            "'cancelled','expired','hidden')",
            name="status",
        ),
        CheckConstraint(
            "visibility IN ('city','faculty','dormitory','university')",
            name="visibility",
        ),
        CheckConstraint(
            "held_status IS NULL OR (status = 'hidden' AND held_status IN "
            "('active','busy','completed','cancelled','expired'))",
            name="held_status",
        ),
        CheckConstraint("audience IN ('students','community')", name="audience"),
        CheckConstraint(
            "(visibility IN ('city','university') AND dormitory_id IS NULL "
            "AND faculty_id IS NULL) OR "
            "(visibility = 'faculty' AND faculty_id IS NOT NULL "
            "AND dormitory_id IS NULL) OR "
            "(visibility = 'dormitory' AND dormitory_id IS NOT NULL "
            "AND faculty_id IS NULL)",
            name="scope",
        ),
        Index("ix_listing_search", "search_vector", postgresql_using="gin"),
        Index("ix_listing_feed", "city_id", "created_at", "id"),
        Index(
            "ix_listing_archive_cleanup",
            "archived_at",
            "id",
            postgresql_where=text("archived_at IS NOT NULL AND purged_at IS NULL"),
        ),
    )

    event_starts_at: Mapped[datetime | None]
    # For rides this is the end of check-in. The start is the departure.
    event_ends_at: Mapped[datetime | None]
    event_location: Mapped[str | None] = mapped_column(Text)
    event_capacity: Mapped[int | None]
    event_registered: Mapped[int] = mapped_column(default=0, server_default="0")
    # How the organiser marks attendance; NULL for listings without attendance.
    event_attendance_mode: Mapped[str | None] = mapped_column(String(8))

    purchase_unit_price: Mapped[Decimal | None]
    purchase_unit_label: Mapped[str | None]
    purchase_min_units: Mapped[int | None]
    purchase_max_units: Mapped[int | None]
    # Accepted units; a database check keeps it at or below the maximum.
    purchase_taken_units: Mapped[int] = mapped_column(default=0, server_default="0")
    # Units frozen at the collection deadline; NULL while collecting.
    purchase_fixed_units: Mapped[int | None]
    purchase_collection_deadline: Mapped[datetime | None]
    purchase_stage: Mapped[str | None] = mapped_column(String(16))
    purchase_price_changed_at: Mapped[datetime | None]
    purchase_pickup_at: Mapped[datetime | None]
    purchase_pickup_location: Mapped[str | None] = mapped_column(Text)

    trust_min_completed: Mapped[int] = mapped_column(server_default=text("0"))
    trust_no_uncontested_no_shows: Mapped[bool] = mapped_column(
        server_default=text("false")
    )

    @property
    def purchase_payment_started(self) -> bool:
        return self.purchase_pickup_at is not None

    @property
    def purchase_limit(self) -> int | None:
        """The volume available to participants: frozen units once fixed."""
        if self.purchase_stage == PurchaseStage.FIXED:
            return self.purchase_fixed_units
        return self.purchase_max_units

    @property
    def remaining_places(self) -> int | None:
        if self.event_capacity is None:
            return None
        return self.event_capacity - self.event_registered

    author_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    author: Mapped[User] = relationship(lazy="joined", innerjoin=True)

    @property
    def author_name(self) -> str:
        return f"{self.author.first_name} {self.author.last_name}"

    kind: Mapped[str] = mapped_column(String(32))
    title: Mapped[str] = mapped_column(Text)
    description: Mapped[str] = mapped_column(Text)
    exchange_terms: Mapped[str | None] = mapped_column(Text)
    points_duration_minutes: Mapped[int | None]
    help_location: Mapped[str | None] = mapped_column(Text)
    search_vector: Mapped[Any] = mapped_column(
        TSVECTOR,
        Computed(
            "setweight(to_tsvector('russian'::regconfig, title), 'A') || "
            "setweight(to_tsvector('english'::regconfig, title), 'A') || "
            "setweight(to_tsvector('russian'::regconfig, description), 'B') || "
            "setweight(to_tsvector('english'::regconfig, description), 'B')",
            persisted=True,
        ),
        deferred=True,
    )
    status: Mapped[str] = mapped_column(String(16), default=ListingStatus.ACTIVE)
    visibility: Mapped[str] = mapped_column(String(16))
    audience: Mapped[str] = mapped_column(String(16), default=Audience.STUDENTS)
    city_id: Mapped[UUID] = mapped_column(ForeignKey("university_city.id"))
    city: Mapped[City] = relationship(lazy="joined", innerjoin=True)

    @property
    def city_timezone(self) -> str:
        return self.city.timezone

    faculty_id: Mapped[UUID | None] = mapped_column(ForeignKey("university_faculty.id"))
    dormitory_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("university_dormitory.id")
    )
    author_dormitory_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("university_dormitory.id")
    )
    version: Mapped[int] = mapped_column(default=1)
    expires_at: Mapped[datetime | None]
    category_id: Mapped[UUID | None] = mapped_column(ForeignKey("listing_category.id"))
    skill: Mapped[Skill | None] = relationship(
        lazy="joined", uselist=False, cascade="all, delete-orphan"
    )
    item: Mapped[Item | None] = relationship(
        lazy="joined", uselist=False, cascade="all, delete-orphan"
    )

    lost_and_found: Mapped[LostAndFound | None] = relationship(
        lazy="joined", uselist=False, cascade="all, delete-orphan"
    )

    ride: Mapped[Ride | None] = relationship(
        lazy="joined", uselist=False, cascade="all, delete-orphan"
    )

    @property
    def ride_destination(self) -> str | None:
        if "ride" in inspect(self).unloaded or self.ride is None:
            return None
        return self.ride.destination

    @property
    def event_no_show_reference(self) -> datetime | None:
        return self.event_starts_at if self.kind == RIDE_KIND else self.event_ends_at

    @property
    def lost_and_found_details(self) -> LostAndFound | None:
        if "lost_and_found" in inspect(self).unloaded:
            return None
        return self.lost_and_found

    @property
    def is_food(self) -> bool:
        return self.category_id == FOOD_CATEGORY_ID

    @property
    def food_deadline(self) -> datetime | None:
        return self.expires_at if self.is_food else None

    @property
    def is_document_notice(self) -> bool:
        details = self.lost_and_found_details
        return details is not None and details.category == LostAndFoundCategory.DOCUMENT

    @property
    def direction(self) -> str | None:
        """Direction of a skill listing; ``None`` for every other kind."""
        # A new non-skill listing has not loaded the relationship; reading it
        # must not start a lazy query while the response is serialized.
        if "skill" in inspect(self).unloaded:
            return None
        return self.skill.direction if self.skill is not None else None

    @property
    def tags(self) -> list[str]:
        if "skill" in inspect(self).unloaded or self.skill is None:
            return []
        return self.skill.tags

    @property
    def preferred_format(self) -> str | None:
        if "skill" in inspect(self).unloaded or self.skill is None:
            return None
        return self.skill.preferred_format

    def clear_service_details(self) -> None:
        self.points_duration_minutes = None
        self.help_location = None
        if self.ride is not None:
            self.ride.destination = None
        if self.lost_and_found is not None:
            self.lost_and_found.place = None
        if self.skill is not None:
            self.skill.tags = []
            self.skill.preferred_format = SkillFormat.ANY

    @property
    def loan_days(self) -> int | None:
        """The author's loan period; ``None`` for every other kind."""
        if "item" in inspect(self).unloaded:
            return None
        return self.item.loan_days if self.item is not None else None

    pinned_until: Mapped[datetime | None]
    hidden_reason: Mapped[str | None] = mapped_column(Text)
    # The status before a moderation hold (#91): set only while the listing
    # is hidden until a decision, so the hold can be released without loss.
    held_status: Mapped[str | None] = mapped_column(String(16))
    moderation_decision_id: Mapped[UUID | None]
    # When the listing last entered the archive (expired, completed or
    # cancelled); cleared when it leaves it. Retention counts from here.
    archived_at: Mapped[datetime | None]
    club_page_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("community_page.id"), index=True
    )
    # Archive cleanup removed the description and photos; the row stays
    # so interactions, history and reviews remain readable.
    purged_at: Mapped[datetime | None]


class Skill(Base):
    """Type details of a skill listing: it offers or requests a lesson."""

    __tablename__ = "listing_skill"
    __table_args__ = (
        CheckConstraint("direction IN ('teach','learn')", name="direction"),
        CheckConstraint(
            "preferred_format IN ('in_person','online','any')",
            name="preferred_format",
        ),
    )
    listing_id: Mapped[UUID] = mapped_column(ForeignKey("listing.id"), primary_key=True)
    direction: Mapped[str] = mapped_column(String(16))
    tags: Mapped[list[str]] = mapped_column(JSONB, server_default=text("'[]'::jsonb"))
    preferred_format: Mapped[str] = mapped_column(String(16), server_default="any")
    tags_search_vector: Mapped[Any] = mapped_column(
        TSVECTOR,
        Computed(
            "setweight(to_tsvector('russian'::regconfig, tags), 'B') || "
            "setweight(to_tsvector('english'::regconfig, tags), 'B')",
            persisted=True,
        ),
        deferred=True,
    )


class Item(Base):
    """Details shared by giveaway, exchange and loan scenarios.

    A loan also carries the author's loan period: the return deadline is
    counted from the confirmed handover, so one stored period serves every
    borrower instead of a copy of the deadline in the listing and in each
    interaction.
    """

    __tablename__ = "listing_item"
    __table_args__ = (
        CheckConstraint("mode IN ('giveaway','exchange','loan')", name="item_mode"),
        CheckConstraint(
            "(mode = 'loan' AND loan_days IS NOT NULL AND loan_days >= 1) OR "
            "(mode <> 'loan' AND loan_days IS NULL)",
            name="item_loan_days",
        ),
    )
    listing_id: Mapped[UUID] = mapped_column(ForeignKey("listing.id"), primary_key=True)
    mode: Mapped[str] = mapped_column(String(16))
    # The author's loan period in days; counted from the confirmed handover.
    loan_days: Mapped[int | None]


class LostAndFound(Base):
    """Details of a lost or found item or document."""

    __tablename__ = "listing_lost_and_found"
    __table_args__ = (
        CheckConstraint("direction IN ('lost', 'found')", name="direction"),
        CheckConstraint(
            "(category = 'item' AND document_type IS NULL) OR "
            "(category = 'document' AND document_type IS NOT NULL AND "
            "document_type IN ('student_id', 'pass', 'passport', 'other'))",
            name="category_document_type",
        ),
    )

    listing_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing.id", ondelete="CASCADE"), primary_key=True
    )
    direction: Mapped[str] = mapped_column(String(8))
    category: Mapped[str] = mapped_column(String(8))
    document_type: Mapped[str | None] = mapped_column(String(16))
    # Archive cleanup removes the free-text place along with the description.
    place: Mapped[str | None] = mapped_column(Text)
    occurred_on: Mapped[date]


class Ride(Base):
    """The destination of a ride whose departure and seats use event mechanics."""

    __tablename__ = "listing_ride"

    listing_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing.id", ondelete="CASCADE"), primary_key=True
    )
    # Archive cleanup removes the free-text destination with the description.
    destination: Mapped[str | None] = mapped_column(Text)


class Interaction(Entity):
    """Participation in a listing; slot 1 is exclusive for single items.

    Capacity scenarios can allocate multiple slots; unlimited scenarios
    use NULL, which PostgreSQL excludes from uniqueness comparisons.
    Help and lost-and-found applications use NULL slots. The selected one
    carries ``executor``. Only one can be accepted per listing while the other
    applications stay pending as a reserve.
    An exchange offer is an interaction with a NULL slot and a description
    of the item the participant offers, so several offers coexist.
    """

    __tablename__ = "listing_interaction"
    __table_args__ = (
        CheckConstraint(
            "status IN ('pending','accepted','rejected','cancelled',"
            "'completed','no_show')",
            name="status",
        ),
        Index(
            "uq_listing_one_active_interaction",
            "listing_id",
            "slot",
            unique=True,
            postgresql_where=text("status IN ('pending', 'accepted')"),
        ),
        Index(
            "uq_listing_one_executor",
            "listing_id",
            unique=True,
            postgresql_where=text("status = 'accepted' AND executor"),
        ),
        CheckConstraint(
            "completion_method IS NULL OR "
            "completion_method IN ('qr','no_meeting','moderator')",
            name="completion_method",
        ),
        CheckConstraint(
            "(completion_method IS NULL AND completed_at IS NULL "
            "AND completion_weight IS NULL) OR "
            "(completion_method IS NOT NULL AND completed_at IS NOT NULL "
            "AND completion_weight IS NOT NULL AND completion_weight >= 0)",
            name="completion_complete",
        ),
        CheckConstraint("units IS NULL OR units > 0", name="units"),
        CheckConstraint(
            "cancelled_by IS NULL OR cancelled_by IN ('author','participant','system')",
            name="cancelled_by",
        ),
        CheckConstraint(
            "(cancelled_by IS NULL AND cancellation_reason IS NULL "
            "AND NOT late_cancelled) OR status = 'cancelled'",
            name="cancellation_complete",
        ),
        Index(
            "ix_listing_interaction_late_cancelled",
            "participant_id",
            postgresql_where=text("late_cancelled"),
        ),
    )
    listing_id: Mapped[UUID] = mapped_column(ForeignKey("listing.id"))
    # Loaded explicitly by participant views; mutations lock the listing.
    listing: Mapped[Listing] = relationship(lazy="raise", viewonly=True)
    # Preserve explicit None for unlimited capacity; only omission defaults to 1.
    slot: Mapped[int | None] = mapped_column(Integer().evaluates_none(), default=1)
    participant_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    participant: Mapped[User] = relationship(
        lazy="joined", innerjoin=True, foreign_keys=[participant_id]
    )

    @property
    def participant_name(self) -> str:
        return f"{self.participant.first_name} {self.participant.last_name}"

    status: Mapped[str] = mapped_column(String(16), default=InteractionStatus.PENDING)
    # Selected help or lost-and-found response; other applications stay pending.
    executor: Mapped[bool] = mapped_column(default=False)

    stage: Mapped[str | None] = mapped_column(String(32))
    response_due_at: Mapped[datetime | None]
    # An accepted item reservation lasts until this moment: the configured
    # reservation window, extended by a scheduled meeting to its time.
    moderation_pending_at: Mapped[datetime | None]
    reservation_due_at: Mapped[datetime | None]
    # When the borrowed item is due back: the confirmed handover plus the
    # author's loan period. NULL for every other scenario and until the
    # handover; kept after a "not returned" mark, where it stays overdue.
    return_due_at: Mapped[datetime | None]
    # What a participant offers in exchange; NULL for other scenarios.
    offer_description: Mapped[str | None] = mapped_column(Text)
    claim_description: Mapped[str | None] = mapped_column(Text)
    # A purchase share: the number of units this participant took.
    units: Mapped[int | None]
    # Set while the participant asks to leave a fixed purchase.
    leave_requested_at: Mapped[datetime | None]

    # Set together when the interaction is completed: how it was confirmed
    # and the weight its review contributes to the rating.
    completion_method: Mapped[str | None] = mapped_column(String(16))
    completed_at: Mapped[datetime | None] = mapped_column(index=True)
    completion_weight: Mapped[float | None]

    # Set when the interaction is cancelled: who ended it, why (the author's
    # reason) and whether it counted as a late cancellation by the participant.
    cancelled_by: Mapped[str | None] = mapped_column(String(16))
    cancellation_reason: Mapped[str | None] = mapped_column(Text)
    late_cancelled: Mapped[bool] = mapped_column(default=False)
    # The last author-side change of time, place, price or event conditions.
    # A participant who cancels after it is not counted as late (#55).
    conditions_changed_at: Mapped[datetime | None]
    conditions_changed_by_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("identity_user.id")
    )

    @property
    def without_meeting(self) -> bool:
        """Whether the interaction was completed by mutual confirmation."""
        return self.completion_method == CompletionMethod.NO_MEETING

    @property
    def overdue(self) -> bool:
        """Whether a loan is past its return deadline.

        A flag, never a status: an overdue loan stays accepted until it is
        returned or marked "not returned", and the flag is derived from the
        stored deadline instead of a column that could drift from it.
        """
        return self.return_due_at is not None and self.return_due_at < clock.now()

    meeting: Mapped[Meeting | None] = relationship(
        lazy="joined", uselist=False, cascade="all, delete-orphan"
    )
    options: Mapped[list[LessonOption]] = relationship(
        lazy="selectin",
        cascade="all, delete-orphan",
        order_by="LessonOption.position",
    )


class PaymentClaim(Entity):
    """One two-sided payment mark of a fixed group purchase share.

    The participant claims the share was paid; the organiser answers with
    a confirmation or a rejection. Only the latest attempt per share is
    active: a rejected claim may be repeated, a confirmed one stays as the
    evidence the share was paid. While a moderator decides a payment
    dispute (#94) the claim is ``disputed`` and neither side may answer it,
    so the obligation cannot disappear through a parallel cancellation.
    """

    __tablename__ = "listing_payment_claim"
    __table_args__ = (
        CheckConstraint(
            "status IN ('claimed','disputed','confirmed','rejected')",
            name="status",
        ),
        CheckConstraint("version > 0", name="version_positive"),
        CheckConstraint(
            "(responded_at IS NULL) = (responded_by_id IS NULL)",
            name="response_complete",
        ),
        CheckConstraint(
            "(status IN ('confirmed','rejected')) = (responded_at IS NOT NULL)",
            name="response_required",
        ),
        Index(
            "uq_listing_payment_claim_active",
            "interaction_id",
            unique=True,
            postgresql_where=text("status IN ('claimed','disputed')"),
        ),
        Index(
            "uq_listing_payment_claim_confirmed",
            "interaction_id",
            unique=True,
            postgresql_where=text("status = 'confirmed'"),
        ),
        Index("ix_listing_payment_claim_listing", "listing_id", "created_at"),
    )

    listing_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing.id", ondelete="CASCADE")
    )
    interaction_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing_interaction.id", ondelete="CASCADE")
    )
    participant_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    status: Mapped[str] = mapped_column(String(16), default=PaymentClaimStatus.CLAIMED)
    claimed_at: Mapped[datetime] = mapped_column(default=clock.now)
    responded_at: Mapped[datetime | None]
    responded_by_id: Mapped[UUID | None] = mapped_column(ForeignKey("identity_user.id"))
    # Optimistic concurrency of the organiser answer and the dispute.
    version: Mapped[int] = mapped_column(default=1)


class Meeting(Entity):
    """Time and place of an accepted interaction, agreed or only proposed.

    One row per interaction holds the effective meeting (``scheduled_*``)
    and the current pending proposal (``proposed_*``). A counter-proposal
    replaces the pending one; it takes effect only when accepted, and
    ``version`` rejects acceptance of a proposal that has been replaced.
    """

    __tablename__ = "listing_meeting"
    __table_args__ = (
        CheckConstraint("version >= 1", name="version_positive"),
        CheckConstraint(
            "(scheduled_at IS NULL AND location IS NULL "
            "AND scheduled_by_id IS NULL AND online = false) OR "
            "(scheduled_at IS NOT NULL AND scheduled_by_id IS NOT NULL "
            "AND (online OR location IS NOT NULL))",
            name="scheduled_complete",
        ),
        CheckConstraint(
            "(proposed_at IS NULL AND proposed_location IS NULL "
            "AND proposed_by_id IS NULL) OR (proposed_at IS NOT NULL "
            "AND proposed_location IS NOT NULL AND proposed_by_id IS NOT NULL)",
            name="proposal_complete",
        ),
        CheckConstraint(
            "scheduled_at IS NOT NULL OR proposed_at IS NOT NULL",
            name="has_values",
        ),
    )
    interaction_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing_interaction.id"), unique=True
    )
    scheduled_at: Mapped[datetime | None]
    location: Mapped[str | None] = mapped_column(Text)
    online: Mapped[bool] = mapped_column(default=False)
    scheduled_by_id: Mapped[UUID | None] = mapped_column(ForeignKey("identity_user.id"))
    proposed_at: Mapped[datetime | None]
    proposed_location: Mapped[str | None] = mapped_column(Text)
    proposed_by_id: Mapped[UUID | None] = mapped_column(ForeignKey("identity_user.id"))
    version: Mapped[int] = mapped_column(default=1)

    @property
    def status(self) -> MeetingStatus:
        return MeetingStatus.PROPOSED if self.proposed_at else MeetingStatus.SCHEDULED


class NoMeetingConfirmation(Entity):
    """One participant's consent to complete an interaction without a meeting.

    Two rows (one per participant) complete an accepted online lesson or a
    help interaction that needs no meeting. ``agreed_at`` is the same server
    moment in both rows: the scheduled online lesson time, or the moment the
    first participant confirmed a help interaction.
    """

    __tablename__ = "listing_no_meeting_confirmation"
    __table_args__ = (UniqueConstraint("interaction_id", "participant_id"),)
    interaction_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing_interaction.id", ondelete="CASCADE")
    )
    participant_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    agreed_at: Mapped[datetime]


class LessonOptionStatus(StrEnum):
    PROPOSED = "proposed"
    SELECTED = "selected"
    DECLINED = "declined"


class LessonOption(Entity):
    """A time option of a skill lesson, with its place or online flag.

    The responder proposes two or three options; the author selects one, or
    proposes a counter-option that the responder accepts. Exactly one option
    of an interaction becomes selected, and its values become the meeting.
    """

    __tablename__ = "listing_lesson_option"
    __table_args__ = (
        CheckConstraint("position >= 0", name="position"),
        CheckConstraint(
            "(online AND location IS NULL) OR (NOT online AND location IS NOT NULL)",
            name="place",
        ),
        CheckConstraint("status IN ('proposed','selected','declined')", name="status"),
        UniqueConstraint("interaction_id", "position"),
        Index(
            "uq_listing_lesson_option_selected",
            "interaction_id",
            unique=True,
            postgresql_where=text("status = 'selected'"),
        ),
    )
    interaction_id: Mapped[UUID] = mapped_column(ForeignKey("listing_interaction.id"))
    position: Mapped[int]
    time: Mapped[datetime]
    location: Mapped[str | None] = mapped_column(Text)
    online: Mapped[bool] = mapped_column(default=False)
    proposed_by_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    status: Mapped[str] = mapped_column(String(16), default=LessonOptionStatus.PROPOSED)


class WaitlistStatus(StrEnum):
    WAITING = "waiting"
    OFFERED = "offered"
    CLAIMED = "claimed"
    DECLINED = "declined"
    EXPIRED = "expired"
    LEFT = "left"
    REMOVED = "removed"


class WaitlistEntry(Entity):
    """One active queue position per participant and listing.

    Released places are offered in FIFO order for a limited time. Events
    accept immediately; giveaways wait for the author's response. A partial
    index keeps one active position per participant. The offer slot is 1 for
    single-item listings and NULL for events with several concurrent offers.
    """

    __tablename__ = "listing_waitlist"
    __table_args__ = (
        CheckConstraint(
            "status IN ('waiting','offered','claimed','declined','expired',"
            "'left','removed')",
            name="status",
        ),
        CheckConstraint(
            "(offered_at IS NULL) = (offer_expires_at IS NULL)", name="offer_times"
        ),
        CheckConstraint("units IS NULL OR units > 0", name="units"),
        CheckConstraint(
            "offer_units IS NULL OR (offer_units > 0 "
            "AND (units IS NULL OR offer_units <= units))",
            name="offer_units",
        ),
        Index(
            "uq_listing_waitlist_participant",
            "listing_id",
            "participant_id",
            unique=True,
            postgresql_where=text("status IN ('waiting', 'offered')"),
        ),
        Index(
            "uq_listing_waitlist_offer",
            "listing_id",
            "offer_slot",
            unique=True,
            postgresql_where=text("status = 'offered'"),
        ),
        Index(
            "ix_listing_waitlist_queue",
            "listing_id",
            "created_at",
            "id",
            postgresql_where=text("status IN ('waiting', 'offered')"),
        ),
    )
    listing_id: Mapped[UUID] = mapped_column(ForeignKey("listing.id"))
    participant_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    participant: Mapped[User] = relationship(lazy="joined", innerjoin=True)
    status: Mapped[str] = mapped_column(String(16), default=WaitlistStatus.WAITING)
    offer_slot: Mapped[int | None] = mapped_column(
        Integer().evaluates_none(), default=1, server_default="1"
    )
    offered_at: Mapped[datetime | None]
    offer_expires_at: Mapped[datetime | None]
    # A purchase queue position: how many units the member wants, and how
    # many of them an active offer holds.
    units: Mapped[int | None]
    offer_units: Mapped[int | None]
    interaction_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("listing_interaction.id")
    )

    @property
    def participant_name(self) -> str:
        return f"{self.participant.first_name} {self.participant.last_name}"


class ListingEvent(Entity):
    """Append-only history, enforced by a database trigger in the migration."""

    __tablename__ = "listing_event"
    __table_args__ = (
        Index("ix_listing_event_history", "listing_id", "created_at", "id"),
        Index("ix_listing_event_quota", "actor_id", "action", "created_at"),
        Index(
            "ix_listing_event_publication_time",
            "created_at",
            "listing_id",
            postgresql_where=text("action = 'published'"),
        ),
        Index(
            "ix_listing_event_interaction_time",
            "created_at",
            postgresql_where=text("interaction_id IS NOT NULL"),
        ),
        Index(
            "ix_listing_event_offline_qr",
            "interaction_id",
            postgresql_where=text("offline_qr"),
        ),
        # The first accepted event is the interaction's acceptance time; the
        # offline QR lower bound reads it without a duplicate column.
        Index(
            "ix_listing_event_interaction_accepted",
            "interaction_id",
            "created_at",
            postgresql_where=text("status = 'accepted'"),
        ),
        Index(
            "ix_listing_event_interaction_no_show",
            "interaction_id",
            "created_at",
            postgresql_where=text("status = 'no_show'"),
        ),
    )
    listing_id: Mapped[UUID] = mapped_column(ForeignKey("listing.id"))
    interaction_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("listing_interaction.id")
    )
    waitlist_entry_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("listing_waitlist.id")
    )
    actor_id: Mapped[UUID | None] = mapped_column(ForeignKey("identity_user.id"))
    action: Mapped[str] = mapped_column(String(32))
    previous_status: Mapped[str | None] = mapped_column(String(16))
    status: Mapped[str] = mapped_column(String(16))
    version: Mapped[int]

    reason: Mapped[str | None] = mapped_column(Text)
    stage: Mapped[str | None] = mapped_column(String(32))
    details: Mapped[dict[str, Any] | None] = mapped_column(JSONB)
    via_assistant: Mapped[bool] = mapped_column(default=False)
    offline_qr: Mapped[bool] = mapped_column(default=False)


class Favorite(Base):
    """A user's bookmark; the key makes repeated additions a no-op."""

    __tablename__ = "listing_favorite"
    __table_args__ = (Index("ix_listing_favorite_user", "user_id", "created_at"),)
    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id"), primary_key=True
    )
    listing_id: Mapped[UUID] = mapped_column(ForeignKey("listing.id"), primary_key=True)
    listing: Mapped[Listing] = relationship(lazy="joined", innerjoin=True)
    created_at: Mapped[datetime] = mapped_column(default=clock.now)
    available: Mapped[bool] = query_expression()
