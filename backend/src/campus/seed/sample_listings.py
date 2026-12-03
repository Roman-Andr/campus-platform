"""Generate legal listing and interaction snapshots with append-only histories."""

from collections import defaultdict
from collections.abc import Iterator, Sequence
from dataclasses import dataclass
from datetime import datetime, timedelta
from decimal import Decimal
from itertools import batched, pairwise
from random import Random
from typing import Any
from uuid import UUID, uuid7

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Settings
from campus.modules import listings, reputation
from campus.modules.listings import InteractionStatus as InteractionState
from campus.modules.listings import ListingStatus as ListingState
from campus.seed.sample_accounts import Account
from campus.seed.sample_chats import add_chat
from campus.seed.sample_options import SCENARIOS, SampleOptions
from campus.seed.sample_rows import Rows

ITEMS = ("giveaway", "exchange", "loan")
LISTING_BATCH_SIZE = 200
CAMPUS_LOCATION = "Synthetic campus common room"
EVENT_DURATION = timedelta(hours=2)
FUTURE_EVENT_IN = timedelta(days=7)
ORDINARY_EVENT_CAPACITY = 2
LOAD_EVENT_TITLE = "Synthetic peak registration event"


@dataclass(frozen=True, slots=True)
class Example:
    kind: str
    listing: ListingState = ListingState.ACTIVE
    interaction: InteractionState | None = None
    scope: listings.Visibility = listings.Visibility.CITY
    mutual_reviews: bool = False
    paid: bool = False


# Fixed examples supply coverage even when the weighted portion is disabled.
EXAMPLES = (
    Example("giveaway", ListingState.DRAFT),
    Example("giveaway", ListingState.ACTIVE, scope=listings.Visibility.DORMITORY),
    Example("giveaway", ListingState.BUSY, InteractionState.PENDING),
    Example("giveaway", ListingState.EXPIRED, InteractionState.REJECTED),
    Example(
        "exchange",
        ListingState.COMPLETED,
        InteractionState.COMPLETED,
        mutual_reviews=True,
    ),
    Example("loan", ListingState.BUSY, InteractionState.ACCEPTED),
    Example("loan", ListingState.ACTIVE, InteractionState.NO_SHOW),
    Example("skill", ListingState.ACTIVE, InteractionState.COMPLETED),
    Example("skill", ListingState.ACTIVE, InteractionState.ACCEPTED),
    Example("help", ListingState.BUSY, InteractionState.ACCEPTED),
    Example("help", ListingState.CANCELLED, InteractionState.CANCELLED),
    Example("help", ListingState.HIDDEN, scope=listings.Visibility.FACULTY),
    Example("help", scope=listings.Visibility.FACULTY),
    Example("event", ListingState.ACTIVE, InteractionState.ACCEPTED),
    Example("purchase", ListingState.ACTIVE, InteractionState.ACCEPTED),
    Example("purchase", ListingState.ACTIVE, InteractionState.ACCEPTED, paid=True),
)


def examples(options: SampleOptions, rng: Random) -> Iterator[Example]:
    yield from EXAMPLES
    by_scenario = {
        "items": tuple(example for example in EXAMPLES if example.kind in ITEMS),
        **{
            kind: tuple(example for example in EXAMPLES if example.kind == kind)
            for kind in SCENARIOS[1:]
        },
    }
    for _ in range(options.accounts * options.listings_per_account):
        scenario = rng.choices(SCENARIOS, weights=options.scenario_weights)[0]
        yield rng.choice(by_scenario[scenario])


@dataclass(frozen=True, slots=True)
class Snapshot:
    id: UUID
    example: Example
    author: Account
    participant: Account
    created_at: datetime
    changed_at: datetime
    starts_at: datetime
    phase_window: timedelta
    reserve: Account | None = None

    @property
    def accepted_at(self) -> datetime:
        return self.created_at + self.phase_window

    @property
    def published_at(self) -> datetime:
        return self.created_at + self.phase_window / 4


async def create_listings(  # noqa: PLR0913 - input snapshot context
    session: AsyncSession,
    accounts: list[Account],
    options: SampleOptions,
    settings: Settings,
    rng: Random,
    *,
    now: datetime,
) -> UUID:
    category = (
        await session.scalars(
            select(listings.Category.id).where(listings.Category.code == "other")
        )
    ).one()
    students: dict[UUID, list[Account]] = defaultdict(list)
    for account in accounts:
        if account.kind == "student":
            students[account.city].append(account)
    authors = [
        account for account in accounts if account.kind in ("student", "employee")
    ]
    phase_window = (
        min(
            settings.listing_lifetime,
            settings.review_window,
            settings.listing_response_timeout,
        )
        / 16
    )
    for batch in batched(
        enumerate(examples(options, rng), start=1), LISTING_BATCH_SIZE, strict=False
    ):
        rows = Rows()
        for number, example in batch:
            pool = (
                accounts[:4] if example.scope != listings.Visibility.CITY else authors
            )
            author = rng.choice(pool)
            peers = students[author.city]
            # Each campus has a fixed set of peers. The blocked pair belong to
            # different cities, so neither can enter the other's interaction.
            participant = rng.choice(peers)
            while participant == author:
                participant = rng.choice(peers)
            expired = example.listing == ListingState.EXPIRED
            changed = now - phase_window
            created = changed - (
                settings.listing_lifetime + phase_window
                if expired
                else phase_window * 2
            )
            reserve = next(peer for peer in peers if peer not in (author, participant))
            snapshot = Snapshot(
                uuid7(),
                example,
                author,
                participant,
                created,
                changed,
                now + FUTURE_EVENT_IN,
                phase_window,
                reserve,
            )
            add_listing(rows, snapshot, category, settings, number)
        await rows.flush(session)

    # Keep the load event empty and put it in the city with the most students.
    pool = max(students.values(), key=len)
    host, peer = pool[:2]
    load = Snapshot(
        uuid7(),
        Example("event"),
        host,
        peer,
        now - phase_window,
        now,
        now + FUTURE_EVENT_IN,
        phase_window,
    )
    rows = Rows()
    add_listing(rows, load, category, settings, options.event_capacity, load_event=True)
    await rows.flush(session)
    return load.id


def listing_path(example: Example) -> Sequence[ListingState]:
    target = example.listing
    draft, active, busy = ListingState.DRAFT, ListingState.ACTIVE, ListingState.BUSY
    if target == draft:
        return (draft,)
    if target == ListingState.COMPLETED:
        return (draft, active, busy, target)
    if target == ListingState.ACTIVE:
        if example.interaction == InteractionState.NO_SHOW and example.kind == "loan":
            return (draft, active, busy, active)
        return (draft, active)
    return (draft, active, target)


def listing_details(
    snapshot: Snapshot, number: int, *, load_event: bool
) -> dict[str, Any]:
    example = snapshot.example
    if example.kind == "event":
        return {
            "event_capacity": number if load_event else ORDINARY_EVENT_CAPACITY,
            "event_registered": int(example.interaction == InteractionState.ACCEPTED),
            "event_starts_at": snapshot.starts_at,
            "event_ends_at": snapshot.starts_at + EVENT_DURATION,
            "event_location": CAMPUS_LOCATION,
            "event_attendance_mode": listings.AttendanceMode.SELF,
        }
    if example.kind == "purchase":
        return {
            "purchase_unit_price": Decimal("10.00"),
            "purchase_min_units": 1,
            "purchase_max_units": 4,
            "purchase_taken_units": 2,
            "purchase_fixed_units": 2 if example.paid else None,
            "purchase_stage": listings.PurchaseStage.FIXED
            if example.paid
            else listings.PurchaseStage.COLLECTING,
            "purchase_collection_deadline": snapshot.changed_at
            - snapshot.phase_window / 2
            if example.paid
            else snapshot.starts_at,
            "purchase_pickup_at": snapshot.starts_at if example.paid else None,
            "purchase_pickup_location": CAMPUS_LOCATION if example.paid else None,
        }
    return {}


def add_listing(  # noqa: PLR0913 - fixture parameters
    rows: Rows,
    snapshot: Snapshot,
    category: UUID,
    settings: Settings,
    number: int,
    *,
    load_event: bool = False,
) -> None:
    example, author = snapshot.example, snapshot.author
    path = listing_path(example)
    journal = Journal(rows, snapshot)
    journal.listing_event(None, path[0], snapshot.created_at)
    if len(path) > 1:
        journal.listing_event(path[0], path[1], snapshot.published_at)
    if example.interaction is not None:
        add_interaction(journal, settings)
    for previous, target in pairwise(path[1:]):
        if target != ListingState.BUSY:
            journal.listing_event(previous, target, snapshot.changed_at)
    if example.kind == "help" and example.listing == ListingState.BUSY:
        add_reserve(journal)
    expires_at = None
    if (
        example.kind not in listings.PERMANENT_KINDS
        and example.listing != ListingState.DRAFT
    ):
        expires_at = snapshot.published_at + settings.listing_lifetime

    rows.add(
        listings.Listing,
        id=snapshot.id,
        author_id=author.id,
        city_id=author.city,
        kind=example.kind,
        title=LOAD_EVENT_TITLE
        if load_event
        else f"Synthetic {example.kind} {number:06d}",
        description="Artificial campus data for integration and load testing.",
        status=example.listing,
        visibility=example.scope,
        audience=listings.Audience.COMMUNITY
        if author.kind == "employee"
        else listings.Audience.STUDENTS,
        author_dormitory_id=author.dormitory,
        dormitory_id=author.dormitory
        if example.scope == listings.Visibility.DORMITORY
        else None,
        faculty_id=author.faculty
        if example.scope == listings.Visibility.FACULTY
        else None,
        category_id=category,
        created_at=snapshot.created_at,
        updated_at=snapshot.changed_at,
        archived_at=snapshot.changed_at
        if example.listing in listings.ARCHIVED
        else None,
        expires_at=expires_at,
        version=journal.version,
        hidden_reason="Synthetic moderation fixture"
        if example.listing == ListingState.HIDDEN
        else None,
        **listing_details(snapshot, number, load_event=load_event),
    )
    if example.kind in ITEMS:
        rows.add(
            listings.Item,
            listing_id=snapshot.id,
            mode=example.kind,
            loan_days=1 if example.kind == "loan" else None,
        )
    if example.kind == "skill":
        rows.add(
            listings.Skill,
            listing_id=snapshot.id,
            direction=listings.SkillDirection.TEACH,
        )
    if example.kind in ("event", "purchase"):
        members = [author.id]
        if example.interaction == InteractionState.ACCEPTED:
            members.append(snapshot.participant.id)
        add_chat(
            rows,
            members,
            snapshot.changed_at,
            kind=example.kind,
            listing_id=snapshot.id,
        )


class Journal:
    def __init__(self, rows: Rows, snapshot: Snapshot) -> None:
        self.rows = rows
        self.snapshot = snapshot
        self.version = 0

    def listing_event(
        self,
        before: ListingState | None,
        after: ListingState,
        at: datetime,
    ) -> None:
        action = {
            ListingState.DRAFT: "draft_created",
            ListingState.ACTIVE: "published",
            ListingState.BUSY: "reserved",
            ListingState.CANCELLED: "cancelled",
            ListingState.COMPLETED: "completed",
            ListingState.EXPIRED: "expired",
            ListingState.HIDDEN: "hidden",
        }[after]
        if before == ListingState.BUSY and after == ListingState.ACTIVE:
            action = "released"
        self.version += 1
        self.rows.add(
            listings.ListingEvent,
            id=uuid7(),
            listing_id=self.snapshot.id,
            previous_status=before,
            status=after,
            action=action,
            actor_id=self.snapshot.author.id,
            version=self.version,
            created_at=at,
        )

    def interaction_event(  # noqa: PLR0913 - journal fields
        self,
        identifier: UUID,
        before: InteractionState | None,
        after: InteractionState,
        at: datetime,
        actor: UUID,
        *,
        stage: str | None = None,
        action: str = "transition",
    ) -> None:
        self.version += 1
        self.rows.add(
            listings.ListingEvent,
            id=uuid7(),
            listing_id=self.snapshot.id,
            interaction_id=identifier,
            previous_status=before,
            status=after,
            action=action,
            actor_id=actor,
            version=self.version,
            created_at=at,
            stage=stage,
        )


def add_interaction(journal: Journal, settings: Settings) -> None:
    snapshot = journal.snapshot
    example, actor, author = (
        snapshot.example,
        snapshot.participant.id,
        snapshot.author.id,
    )
    target = example.interaction
    if target is None:
        raise ValueError("interaction example requires a status")
    identifier = uuid7()
    request_at = snapshot.published_at + snapshot.phase_window / 4
    stages = [InteractionState.PENDING]
    if example.kind == "purchase":
        stages = [InteractionState.ACCEPTED]
    elif target != InteractionState.PENDING:
        if target in (
            InteractionState.COMPLETED,
            InteractionState.NO_SHOW,
            InteractionState.CANCELLED,
        ):
            stages.append(InteractionState.ACCEPTED)
        stages.append(target)
    stage: str | None = None
    for previous, current in zip([None, *stages], stages, strict=False):
        stage = (
            listings.PurchaseStage.COLLECTING if example.kind == "purchase" else None
        )
        at = (
            request_at
            if previous is None
            else (
                snapshot.accepted_at
                if current == InteractionState.ACCEPTED
                else snapshot.changed_at
            )
        )
        action = (
            "share_joined"
            if example.kind == "purchase"
            else ("requested" if previous is None else "transition")
        )
        journal.interaction_event(
            identifier,
            previous,
            current,
            at,
            actor
            if previous is None or current == InteractionState.CANCELLED
            else author,
            stage=stage,
            action=action,
        )
        reserved = (
            InteractionState.PENDING
            if example.kind in ("giveaway", "loan")
            else InteractionState.ACCEPTED
        )
        if current == reserved and ListingState.BUSY in listing_path(example):
            journal.listing_event(ListingState.ACTIVE, ListingState.BUSY, at)

    if example.paid:
        stage = add_payment(journal, identifier)
    if example.kind == "loan" and target == InteractionState.ACCEPTED:
        stage = listings.LoanStage.ISSUED
        journal.interaction_event(
            identifier,
            target,
            target,
            snapshot.changed_at,
            author,
            stage=stage,
            action="stage_changed",
        )
    completed = target == InteractionState.COMPLETED
    due_at = None
    if (
        target == InteractionState.PENDING
        and listings.TYPE_POLICIES[example.kind].author_response_deadline
    ):
        due_at = request_at + settings.listing_response_timeout
    journal.rows.add(
        listings.Interaction,
        id=identifier,
        listing_id=snapshot.id,
        participant_id=actor,
        status=target,
        created_at=request_at,
        updated_at=snapshot.changed_at,
        stage=stage,
        slot=1 if example.kind in ("giveaway", "loan") else None,
        executor=example.kind == "help" and InteractionState.ACCEPTED in stages,
        units=2 if example.kind == "purchase" else None,
        offer_description="Synthetic offer of a textbook"
        if example.kind == "exchange"
        else None,
        response_due_at=due_at,
        return_due_at=snapshot.changed_at + timedelta(days=1)
        if stage == listings.LoanStage.ISSUED
        else None,
        cancelled_by=listings.CancellationActor.PARTICIPANT
        if target == InteractionState.CANCELLED
        else None,
        completion_method=listings.CompletionMethod.QR if completed else None,
        completed_at=snapshot.changed_at if completed else None,
        completion_weight=settings.rating_weight_qr if completed else None,
    )
    add_interaction_details(journal.rows, snapshot, identifier)
    if completed:
        add_reviews(journal.rows, snapshot, identifier, settings)


def add_payment(journal: Journal, interaction_id: UUID) -> str:
    snapshot = journal.snapshot
    fixed_at = snapshot.changed_at - snapshot.phase_window / 2
    status = InteractionState.ACCEPTED
    journal.interaction_event(
        interaction_id,
        status,
        status,
        fixed_at,
        snapshot.author.id,
        stage=listings.PurchaseStage.FIXED,
        action="stage_changed",
    )
    journal.interaction_event(
        interaction_id,
        status,
        status,
        snapshot.changed_at,
        snapshot.author.id,
        stage=listings.PURCHASE_PAID,
        action="payment_confirmed",
    )
    journal.rows.add(
        listings.PaymentClaim,
        listing_id=snapshot.id,
        interaction_id=interaction_id,
        participant_id=snapshot.participant.id,
        status=listings.PaymentClaimStatus.CONFIRMED,
        claimed_at=fixed_at + snapshot.phase_window / 4,
        responded_at=snapshot.changed_at,
        responded_by_id=snapshot.author.id,
        version=2,
    )
    return listings.PURCHASE_PAID


def add_interaction_details(rows: Rows, snapshot: Snapshot, identifier: UUID) -> None:
    example = snapshot.example
    if example.kind == "purchase":
        return
    effective_at = snapshot.starts_at
    if example.interaction != InteractionState.ACCEPTED or example.kind == "loan":
        effective_at = snapshot.accepted_at + snapshot.phase_window / 4
    if example.interaction in (
        InteractionState.ACCEPTED,
        InteractionState.COMPLETED,
        InteractionState.NO_SHOW,
    ):
        rows.add(
            listings.Meeting,
            interaction_id=identifier,
            scheduled_at=effective_at,
            location=CAMPUS_LOCATION,
            scheduled_by_id=snapshot.author.id,
        )
    if example.kind == "skill":
        for position in range(2):
            rows.add(
                listings.LessonOption,
                interaction_id=identifier,
                position=position,
                time=effective_at + position * snapshot.phase_window,
                location=CAMPUS_LOCATION,
                proposed_by_id=snapshot.participant.id,
                status=listings.LessonOptionStatus.DECLINED
                if position
                else listings.LessonOptionStatus.SELECTED,
            )
    if example.interaction == InteractionState.NO_SHOW:
        rows.add(
            reputation.NoShowMark,
            listing_id=snapshot.id,
            interaction_id=identifier,
            reporter_id=snapshot.author.id,
            subject_id=snapshot.participant.id,
            reason="Synthetic missed meeting",
            created_at=snapshot.changed_at,
        )


def add_reviews(
    rows: Rows,
    snapshot: Snapshot,
    interaction_id: UUID,
    settings: Settings,
) -> None:
    pair = [(snapshot.participant.id, snapshot.author.id)]
    if snapshot.example.mutual_reviews:
        pair.append((snapshot.author.id, snapshot.participant.id))
    reviewed_at = snapshot.changed_at + snapshot.phase_window / 2
    for index, (author_id, subject_id) in enumerate(pair):
        rows.add(
            reputation.Review,
            listing_id=snapshot.id,
            interaction_id=interaction_id,
            kind=snapshot.example.kind,
            author_id=author_id,
            subject_id=subject_id,
            rating=5 - index,
            text="Synthetic review",
            created_at=reviewed_at,
            reveal_at=snapshot.changed_at + settings.review_window,
            published_at=reviewed_at if snapshot.example.mutual_reviews else None,
        )


def add_reserve(journal: Journal) -> None:
    snapshot = journal.snapshot
    if snapshot.reserve is None:
        raise ValueError("help request needs a reserve participant")
    identifier = uuid7()
    journal.interaction_event(
        identifier,
        None,
        InteractionState.PENDING,
        snapshot.changed_at,
        snapshot.reserve.id,
        action="requested",
    )
    journal.rows.add(
        listings.Interaction,
        id=identifier,
        listing_id=snapshot.id,
        participant_id=snapshot.reserve.id,
        slot=None,
        status=InteractionState.PENDING,
        created_at=snapshot.changed_at,
    )
