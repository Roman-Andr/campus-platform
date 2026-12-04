"""Compute badge progress from completed interactions and grant durable awards."""

from uuid import UUID, uuid5

from pydantic import BaseModel, ConfigDict
from sqlalchemy import case, delete, func, or_, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker
from sqlalchemy.orm import aliased

from campus.core import clock
from campus.core.anonymization import AccountAnonymized, on_account_anonymized
from campus.core.config import Locale, Settings, get_settings
from campus.core.data_export import register_export_section
from campus.core.i18n import N_
from campus.core.jobs import JobInfo
from campus.core.outbox import outbox_handlers
from campus.core.web import Instant
from campus.modules.identity import InheritedNoShow, User
from campus.modules.listings import (
    LOST_AND_FOUND_KIND,
    RIDE_KIND,
    SIGNUP_KINDS,
    CompletionMethod,
    Interaction,
    InteractionStatus,
    Listing,
    ListingStatus,
    PurchaseStage,
    Skill,
    SkillDirection,
)
from campus.modules.notifications import (
    NotificationEvent,
    effective_settings,
    notify,
    register_validator,
)
from campus.modules.reputation.aggregates import monthly_pair_interactions
from campus.modules.reputation.models import (
    AttendanceRecord,
    BadgeDefinition,
    NoShowMark,
    NoShowStatus,
    UserBadge,
)

BADGE_CHECK_TOPIC = "reputation.check_badges"
BADGE_AWARDED = "reputation.badge_awarded"
BADGE_MESSAGE = N_("You earned a badge.")
ACCEPTED = InteractionStatus.ACCEPTED
COMPLETED = InteractionStatus.COMPLETED


class BadgeAwardRecord(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    badge_code: str
    awarded_at: Instant


class BadgeOutput(BaseModel):
    code: str
    name: str
    description: str
    awarded_at: Instant


class BadgeProgressOutput(BaseModel):
    code: str
    name: str
    description: str
    current: int
    target: int
    blocked_by_no_shows: bool = False


def thresholds(settings: Settings) -> dict[str, int]:
    return {
        "first_step": settings.badge_first_step,
        "generous_hand": settings.badge_generous_hand,
        "mentor": settings.badge_mentor,
        "lifelong_student": settings.badge_lifelong_student,
        "helping_hand": settings.badge_helping_hand,
        "organizer": settings.badge_organizer,
        "group_buyer": settings.badge_group_buyer,
        "ride_sharer": settings.badge_ride_sharer,
        "good_find": settings.badge_good_find,
        "reliable": settings.badge_reliable,
    }


async def badge_counts(
    session: AsyncSession, user_id: UUID, settings: Settings
) -> tuple[dict[str, int], bool]:
    """Return progress counts and whether the account has a counted no-show."""
    now = clock.now()
    author = Listing.author_id == user_id
    participant = Interaction.participant_id == user_id
    teaches = author == (Skill.direction == SkillDirection.TEACH)
    returns_find = or_(
        author & Listing.lost_and_found.has(direction="found"),
        participant & Listing.lost_and_found.has(direction="lost"),
    )
    ranked = monthly_pair_interactions(user_id)
    another_share = aliased(Interaction)
    pending_share = (
        select(another_share.id)
        .where(another_share.listing_id == Listing.id, another_share.status == ACCEPTED)
        .exists()
    )
    purchase_count = func.count(func.distinct(Listing.id)).filter(
        Listing.kind == "purchase",
        author,
        Listing.purchase_stage == PurchaseStage.FIXED,
        ~pending_share,
    )
    direct = (
        await session.execute(
            select(
                func.count().label("completed"),
                func.count().filter(Listing.kind == "giveaway", author).label("gifts"),
                func.count().filter(Listing.kind == "skill", teaches).label("taught"),
                func.count().filter(Listing.kind == "skill", ~teaches).label("learned"),
                func.count()
                .filter(Listing.kind == "help", participant)
                .label("helped"),
                purchase_count.label("purchases"),
                func.count()
                .filter(
                    Listing.kind == LOST_AND_FOUND_KIND,
                    returns_find,
                )
                .label("returns"),
            )
            .select_from(Interaction)
            .join(Listing, Listing.id == Interaction.listing_id)
            .outerjoin(Skill, Skill.listing_id == Listing.id)
            .outerjoin(ranked, ranked.c.interaction_id == Interaction.id)
            .where(
                or_(author, participant),
                Interaction.status == COMPLETED,
                Interaction.completed_at <= now,
                Listing.kind.not_in(SIGNUP_KINDS),
                or_(
                    Interaction.completion_method.is_distinct_from(
                        CompletionMethod.NO_MEETING
                    ),
                    ranked.c.place <= settings.rating_pair_monthly_limit,
                ),
            )
        )
    ).one()

    # The same attendance adjudication deadline is used by the listing
    # workflow. A registration alone does not prove participation.
    did_not_take_place = (
        select(NoShowMark.id)
        .where(NoShowMark.listing_id == Listing.id, NoShowMark.interaction_id.is_(None))
        .exists()
    )
    attended = (
        select(
            Listing.kind.label("kind"),
            author.label("organized"),
            func.count().label("marked"),
        )
        .select_from(Listing)
        .join(AttendanceRecord, AttendanceRecord.listing_id == Listing.id)
        .join(Interaction, Interaction.id == AttendanceRecord.interaction_id)
        .where(
            Listing.kind.in_(SIGNUP_KINDS),
            Listing.status != ListingStatus.CANCELLED,
            Listing.held_status.is_distinct_from(ListingStatus.CANCELLED),
            case(
                (Listing.kind == RIDE_KIND, Listing.event_starts_at),
                else_=Listing.event_ends_at,
            )
            <= now - settings.event_no_show_after,
            AttendanceRecord.removed_at.is_(None),
            Interaction.status.in_((ACCEPTED, COMPLETED)),
            ~did_not_take_place,
        )
        .group_by(Listing.id)
        .having(or_(author, func.bool_or(participant)))
        .subquery()
    )
    scheduled = (
        await session.execute(
            select(
                func.count().label("completed"),
                func.count()
                .filter(
                    attended.c.kind == "event",
                    attended.c.organized,
                    attended.c.marked >= settings.badge_organizer_attendees,
                )
                .label("organized"),
                func.count().filter(attended.c.kind == RIDE_KIND).label("rides"),
            )
        )
    ).one()
    no_shows = await session.scalar(
        select(
            or_(
                select(NoShowMark.id)
                .where(
                    NoShowMark.subject_id == user_id,
                    NoShowMark.status == NoShowStatus.COUNTED,
                )
                .exists(),
                select(InheritedNoShow.user_id)
                .where(InheritedNoShow.user_id == user_id)
                .exists(),
            )
        )
    )
    completed = direct.completed + scheduled.completed
    return {
        "first_step": completed,
        "generous_hand": direct.gifts,
        "mentor": direct.taught,
        "lifelong_student": direct.learned,
        "helping_hand": direct.helped,
        "organizer": scheduled.organized,
        "group_buyer": direct.purchases,
        "ride_sharer": scheduled.rides,
        "good_find": direct.returns,
        "reliable": completed,
    }, bool(no_shows)


async def award_badges(session: AsyncSession, user_id: UUID, settings: Settings) -> int:
    """Award badges and enqueue notifications in the same transaction."""
    # Serialize with anonymization, including the case with no previous awards.
    active = await session.scalar(
        select(User.id)
        .where(User.id == user_id, User.anonymized_at.is_(None))
        .with_for_update(key_share=True)
    )
    if active is None:
        return 0
    earned = set(
        await session.scalars(
            select(UserBadge.badge_code).where(UserBadge.user_id == user_id)
        )
    )
    targets = thresholds(settings)
    if earned.issuperset(targets):
        return 0
    counts, blocked = await badge_counts(session, user_id, settings)
    eligible = [
        code
        for code, target in targets.items()
        if code not in earned
        and counts[code] >= target
        and not (code == "reliable" and blocked)
    ]
    if not eligible:
        return 0
    awarded = await session.scalars(
        insert(UserBadge)
        .values(
            [
                {"user_id": user_id, "badge_code": code, "awarded_at": clock.now()}
                for code in eligible
            ]
        )
        .on_conflict_do_nothing()
        .returning(UserBadge.badge_code)
    )
    codes = list(awarded)
    for code in codes:
        notify(
            session,
            {user_id},
            BADGE_AWARDED,
            {"badge_code": code},
            message=BADGE_MESSAGE,
            event_id=uuid5(user_id, f"badge:{code}"),
        )
    return len(codes)


@outbox_handlers.register(BADGE_CHECK_TOPIC)
async def check_delivered_badges(session: AsyncSession, job: JobInfo) -> None:
    settings = get_settings()
    for user_id in sorted({UUID(value) for value in job.payload["users"]}):
        await award_badges(session, user_id, settings)


@register_validator(BADGE_AWARDED)
async def validate_badge_notification(
    session: AsyncSession, event: NotificationEvent
) -> bool:
    if len(event.recipients) != 1:
        return False
    (user_id,) = event.recipients
    active = await session.scalar(
        select(User.id)
        .where(User.id == user_id, User.anonymized_at.is_(None))
        .with_for_update(key_share=True)
    )
    if active is None:
        return False
    preferences = await effective_settings(session, user_id, get_settings())
    return BADGE_AWARDED not in preferences.disabled_types


def _badge_labels(
    badge: BadgeDefinition, settings: Settings, locale: Locale
) -> tuple[str, str]:
    if locale == "ru":
        name, description = badge.name_ru, badge.description_ru
    else:
        name, description = badge.name_en, badge.description_en
    return name, description.format(attendees=settings.badge_organizer_attendees)


async def profile_badges(
    session: AsyncSession,
    user_id: UUID,
    settings: Settings,
    locale: Locale,
    *,
    own: bool,
) -> tuple[list[BadgeOutput], list[BadgeProgressOutput]]:
    awards = (
        await session.execute(
            select(BadgeDefinition, UserBadge.awarded_at)
            .join(UserBadge, UserBadge.badge_code == BadgeDefinition.code)
            .where(UserBadge.user_id == user_id)
            .order_by(UserBadge.awarded_at, BadgeDefinition.code)
        )
    ).all()
    earned = []
    for badge, awarded_at in awards:
        name, description = _badge_labels(badge, settings, locale)
        earned.append(
            BadgeOutput(
                code=badge.code,
                name=name,
                description=description,
                awarded_at=awarded_at,
            )
        )
    if not own:
        return earned, []
    targets = thresholds(settings)
    definitions = {
        badge.code: badge for badge in await session.scalars(select(BadgeDefinition))
    }
    counts, blocked = await badge_counts(session, user_id, settings)
    awarded_codes = {award.code for award in earned}
    progress = []
    for code, target in targets.items():
        if code in awarded_codes:
            continue
        name, description = _badge_labels(definitions[code], settings, locale)
        progress.append(
            BadgeProgressOutput(
                code=code,
                name=name,
                description=description,
                current=min(counts[code], target),
                target=target,
                blocked_by_no_shows=code == "reliable" and blocked,
            )
        )
    return earned, progress


@register_export_section("badges", list[BadgeAwardRecord])
async def export_badges(session: AsyncSession, user_id: UUID) -> list[BadgeAwardRecord]:
    rows = await session.scalars(
        select(UserBadge)
        .where(UserBadge.user_id == user_id)
        .order_by(UserBadge.awarded_at, UserBadge.badge_code)
    )
    return [BadgeAwardRecord.model_validate(row) for row in rows]


@on_account_anonymized
async def erase_badges(session: AsyncSession, event: AccountAnonymized) -> None:
    await session.execute(delete(UserBadge).where(UserBadge.user_id == event.user_id))


async def backfill_badges(
    sessions: async_sessionmaker[AsyncSession], settings: Settings
) -> int:
    """Scan existing users in bounded batches. Safe to interrupt and repeat."""
    cursor: UUID | None = None
    total = 0
    while True:
        users = select(User.id).where(User.anonymized_at.is_(None)).order_by(User.id)
        if cursor is not None:
            users = users.where(User.id > cursor)
        async with sessions() as session:
            batch = list(await session.scalars(users.limit(settings.job_batch_size)))
        if not batch:
            return total
        for user_id in batch:
            async with sessions.begin() as session:
                total += await award_badges(session, user_id, settings)
        cursor = batch[-1]
