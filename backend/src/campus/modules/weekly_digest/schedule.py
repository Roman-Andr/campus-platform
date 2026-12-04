"""Generate one digest per eligible account and local calendar week."""

from datetime import date, datetime, timedelta
from typing import Annotated
from uuid import UUID
from zoneinfo import ZoneInfo

from sqlalchemy import Select, select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker
from taskiq import AsyncBroker, Context, TaskiqDepends

from campus.core import clock
from campus.core.config import Settings, get_settings
from campus.core.i18n import N_
from campus.core.outbox import add_message
from campus.core.tasks import WorkerResources
from campus.core.timezones import local_to_utc
from campus.modules.identity import (
    User,
    UserEmail,
    active_account_block_exists,
    lock_account_access,
)
from campus.modules.notifications import (
    WEEKLY_DIGEST,
    NotificationEvent,
    effective_settings,
    lock_notification_settings,
    notify,
    register_validator,
)
from campus.modules.university import AccountType, City
from campus.modules.weekly_digest.content import digest_content
from campus.modules.weekly_digest.models import WeeklyDigest

TASK = "campus.weekly_digest.generate"
EMAIL_TOPIC = "weekly_digest.email"
READY = N_("Your weekly campus digest is ready.")


def due_week(moment: datetime, timezone: str, settings: Settings) -> date | None:
    day = moment.astimezone(ZoneInfo(timezone)).date()
    monday = day - timedelta(days=day.weekday())
    scheduled = monday + timedelta(days=settings.weekly_digest_weekday)
    try:
        due = local_to_utc(scheduled, settings.weekly_digest_time, timezone)
    except ValueError:
        return None  # Skip an occurrence in a DST gap.
    return monday if moment >= due else None


def eligible_users() -> Select[User]:
    verified = (
        select(UserEmail.id)
        .where(
            UserEmail.user_id == User.id,
            UserEmail.email == User.email,
            UserEmail.kind == "corporate",
            UserEmail.verified_at.is_not(None),
        )
        .exists()
    )
    return select(User).where(
        User.account_type.in_(tuple(AccountType)),
        User.deletion_due_at.is_(None),
        User.anonymized_at.is_(None),
        verified,
        ~active_account_block_exists(User.id),
    )


async def eligible_recipient(session: AsyncSession, user_id: UUID) -> User | None:
    await lock_account_access(session, user_id)
    return await session.scalar(eligible_users().where(User.id == user_id))


async def generate_digest(
    session: AsyncSession, settings: Settings, user_id: UUID, moment: datetime
) -> None:
    await lock_account_access(session, user_id)
    await lock_notification_settings(session, user_id)
    recipient = (
        await session.execute(
            eligible_users()
            .add_columns(City.timezone)
            .join(City, City.id == User.city_id)
            .where(User.id == user_id)
        )
    ).one_or_none()
    if recipient is None:
        return
    user, timezone = recipient
    week = due_week(moment, timezone, settings)
    if (
        week is None
        or await session.scalar(
            select(WeeklyDigest.id).where(
                WeeklyDigest.user_id == user_id, WeeklyDigest.week_start == week
            )
        )
        is not None
    ):
        return
    prefs = await effective_settings(session, user_id, settings)
    email = (
        prefs.digest_email
        and settings.weekly_digest_web_url is not None
        and settings.smtp_host is not None
    )
    selection_at = clock.now()
    content = (
        await digest_content(session, user, settings, selection_at)
        if email or prefs.digest_in_app
        else None
    )
    digest = WeeklyDigest(
        user_id=user_id,
        week_start=week,
        selection_at=selection_at,
        event_ids=[entry.id for entry in content.events] if content else [],
        purchase_ids=[entry.id for entry in content.purchases] if content else [],
        topic_ids=[topic.id for topic in content.topics] if content else [],
        email_queued=bool(email and content and content.has_items),
    )
    session.add(digest)
    if content is None or not content.has_items:
        return
    await session.flush()
    if prefs.digest_in_app:
        notify(
            session,
            {user_id},
            WEEKLY_DIGEST,
            {"digest_id": str(digest.id)},
            READY,
            event_id=digest.id,
        )
    if digest.email_queued:
        add_message(session, EMAIL_TOPIC, {"digest_id": str(digest.id)})


async def generate_weekly_digests(
    sessions: async_sessionmaker[AsyncSession], settings: Settings
) -> None:
    moment = clock.now()
    async with sessions() as session:
        zones = (await session.scalars(select(City.timezone).distinct())).all()
    for timezone in zones:
        week = due_week(moment, timezone, settings)
        if week is None:
            continue
        await generate_in_zone(sessions, settings, moment, timezone, week)


async def generate_in_zone(
    sessions: async_sessionmaker[AsyncSession],
    settings: Settings,
    moment: datetime,
    timezone: str,
    week: date,
) -> None:
    pending = (
        eligible_users()
        .with_only_columns(User.id)
        .join(City, City.id == User.city_id)
        .where(
            City.timezone == timezone,
            ~select(WeeklyDigest.id)
            .where(WeeklyDigest.user_id == User.id, WeeklyDigest.week_start == week)
            .exists(),
        )
        .order_by(User.id)
        .limit(settings.job_batch_size)
    )
    after: UUID | None = None
    while True:
        async with sessions() as session:
            query = pending if after is None else pending.where(User.id > after)
            users = (await session.scalars(query)).all()
        if not users:
            return
        for user_id in users:
            async with sessions() as session, session.begin():
                await generate_digest(session, settings, user_id, moment)
        after = users[-1]


@register_validator(WEEKLY_DIGEST)
async def in_app_digest_available(
    session: AsyncSession, event: NotificationEvent
) -> bool:
    (user_id,) = event.recipients
    user = await eligible_recipient(session, user_id)
    if user is None:
        return False
    await lock_notification_settings(session, user_id)
    settings = get_settings()
    prefs = await effective_settings(session, user_id, settings)
    if not prefs.digest_in_app:
        return False
    digest = await session.scalar(
        select(WeeklyDigest).where(
            WeeklyDigest.user_id == user_id, WeeklyDigest.id == event.event_id
        )
    )
    return (
        digest is not None
        and (
            await digest_content(session, user, settings, clock.now(), digest)
        ).has_items
    )


async def _generate(context: Annotated[Context, TaskiqDepends()]) -> None:
    resources: WorkerResources = context.state.resources
    await generate_weekly_digests(resources.sessions, resources.settings)


def register_weekly_digest_schedule(broker: AsyncBroker, settings: Settings) -> None:
    broker.register_task(
        _generate,
        TASK,
        schedule=[{"cron": settings.deadlines_cron, "schedule_id": TASK}],
    )
