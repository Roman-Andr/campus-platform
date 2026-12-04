"""Annual corporate address confirmation and scheduled account transitions."""

from dataclasses import dataclass
from datetime import UTC, date, datetime, time, timedelta
from functools import lru_cache
from typing import Annotated
from uuid import UUID
from zoneinfo import ZoneInfo

from sqlalchemy import and_, false, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker
from sqlalchemy.sql.elements import ColumnElement
from taskiq import AsyncBroker, Context, TaskiqDepends

from campus.core import clock
from campus.core.audit import record_action
from campus.core.config import Settings
from campus.core.i18n import N_, translate
from campus.core.mail import queue_email
from campus.core.student_status import student_exited
from campus.core.tasks import WorkerResources
from campus.core.timezones import local_to_utc
from campus.core.web import ProblemError
from campus.modules.identity.affiliations import revoke_user_affiliations
from campus.modules.identity.models import User, UserEmail
from campus.modules.identity.role_management import (
    INACTIVE_ACCOUNT_TYPES,
    LAST_ADMINISTRATOR,
    revoke_user_roles,
)
from campus.modules.identity.roles import revoke_headman_roles
from campus.modules.university import AccountType, City

INACTIVE_TYPE = {
    AccountType.STUDENT: "alumni",
    AccountType.EMPLOYEE: "former_employee",
}
TRANSITION_DEFERRED = "identity.annual_status.transition_deferred"
REASON = "annual_status_unconfirmed"
REMINDER_SUBJECT = N_("Confirm your Campus status")
REMINDER_TEXT = N_(
    "Confirm your status with a code sent to your university email by {date}. "
    "If you miss the deadline, you can finish existing interactions but cannot "
    "create listings or respond to new ones."
)
BACKUP_HINT = N_(
    "Add a backup email to keep signing in if your university mailbox closes."
)
TRANSITION_SUBJECT = N_("Your Campus account status has changed")
TRANSITION_TEXT = N_(
    "The confirmation window ended. You can finish existing interactions and view "
    "your history. Verify a university email with a code to regain active status."
)
DEFERRED_SUBJECT = N_("Campus administrator transition deferred")
DEFERRED_TEXT = N_(
    "Your Campus status is unconfirmed. Your account type and roles are temporarily "
    "preserved because you are the only administrator. Confirm your university email "
    "or arrange for another administrator."
)


@dataclass(frozen=True)
class Window:
    start: datetime
    final_reminder: datetime
    end: datetime
    last_day: date


def _local_day_start(day: date, timezone: str) -> datetime:
    try:
        return local_to_utc(day, time.min, timezone)
    except ValueError:
        # A zone can move its clocks forward at midnight. Move the annual
        # boundary through that gap instead of failing to schedule the day.
        return datetime.combine(day, time.min, ZoneInfo(timezone)).astimezone(UTC)


@lru_cache(maxsize=256)
def _window(
    year: int,
    timezone: str,
    start_day: tuple[int, int],
    end_day: tuple[int, int],
    reminder_days: int,
) -> Window:
    start = date(year, *start_day)
    last_day = date(year, *end_day)
    return Window(
        start=_local_day_start(start, timezone),
        final_reminder=_local_day_start(
            max(start, last_day - timedelta(days=reminder_days)), timezone
        ),
        end=_local_day_start(last_day + timedelta(days=1), timezone),
        last_day=last_day,
    )


def _annual_window(settings: Settings, year: int, timezone: str) -> Window:
    return _window(
        year,
        timezone,
        settings.status_window_start,
        settings.status_window_end,
        settings.annual_status_final_reminder_days,
    )


def confirmation_deadline(
    user: User, settings: Settings, city_timezone: str | None
) -> datetime | None:
    """Exclusive end of the open window if this account still needs a code."""
    if user.anonymized_at is not None or user.account_type not in INACTIVE_TYPE:
        return None
    now = clock.now()
    timezone = city_timezone or settings.notification_default_timezone
    window = _annual_window(settings, now.astimezone(ZoneInfo(timezone)).year, timezone)
    if window.start <= now < window.end and _needs_confirmation(user, window):
        return window.end
    return None


def _needs_confirmation(user: User, window: Window) -> bool:
    return (
        max(user.created_at, user.status_confirmed_at or user.created_at) < window.start
    )


async def record_corporate_confirmation(
    session: AsyncSession, user: User, account_type: AccountType
) -> None:
    """Remember proof under the account row lock and restore a lapsed account."""
    user.status_confirmed_at = clock.now()
    if user.account_type in INACTIVE_ACCOUNT_TYPES:
        user.account_type = account_type
        if account_type == AccountType.EMPLOYEE:
            user.course = None
            await revoke_headman_roles(session, user.id)


def _queue(
    session: AsyncSession, settings: Settings, recipient: str, subject: str, body: str
) -> None:
    queue_email(
        session,
        to=recipient,
        subject=translate(subject, settings.default_locale),
        text=body,
    )


async def _remind(
    session: AsyncSession, user: User, settings: Settings, window: Window, now: datetime
) -> None:
    if not window.start <= now < window.end or not _needs_confirmation(user, window):
        return
    year = window.last_day.year
    final = now >= window.final_reminder
    sent = (
        user.status_final_reminder_year if final else user.status_opening_reminder_year
    )
    if sent == year:
        return
    has_backup = await session.scalar(
        select(UserEmail.id).where(
            UserEmail.user_id == user.id, UserEmail.kind == "backup"
        )
    )
    body = translate(
        REMINDER_TEXT, settings.default_locale, date=window.last_day.isoformat()
    )
    if final:
        user.status_final_reminder_year = year
    else:
        user.status_opening_reminder_year = year
    if has_backup is None and (not final or window.final_reminder == window.start):
        body += "\n\n" + translate(BACKUP_HINT, settings.default_locale)
    _queue(session, settings, user.email, REMINDER_SUBJECT, body)


async def _transition(session: AsyncSession, user: User, settings: Settings) -> None:
    try:
        await revoke_user_roles(session, user_id=user.id, reason=REASON)
    except ProblemError as error:
        if error.problem_type != LAST_ADMINISTRATOR:
            raise
        await record_action(
            session,
            actor_id=None,
            action=TRANSITION_DEFERRED,
            object_type="user",
            object_id=user.id,
            reason=REASON,
            participant_ids=[user.id],
        )
        _queue(
            session,
            settings,
            user.email,
            DEFERRED_SUBJECT,
            translate(DEFERRED_TEXT, settings.default_locale),
        )
        return

    await revoke_user_affiliations(session, user_id=user.id)
    user.account_type = INACTIVE_TYPE[AccountType(user.account_type)]
    await student_exited(session, user.id)
    backup = await session.scalar(
        select(UserEmail.email).where(
            UserEmail.user_id == user.id, UserEmail.kind == "backup"
        )
    )
    _queue(
        session,
        settings,
        backup or user.email,
        TRANSITION_SUBJECT,
        translate(TRANSITION_TEXT, settings.default_locale),
    )


async def _process_user(
    session: AsyncSession,
    user: User,
    settings: Settings,
    now: datetime,
    *,
    reminders: bool,
) -> None:
    city = await session.get(City, user.city_id) if user.city_id else None
    timezone = city.timezone if city else settings.notification_default_timezone
    window = _job_window(settings, now, timezone, reminders=reminders)
    if reminders:
        await _remind(session, user, settings, window, now)
    elif _needs_confirmation(user, window):
        await _transition(session, user, settings)


def _job_window(
    settings: Settings, now: datetime, timezone: str, *, reminders: bool
) -> Window:
    year = now.astimezone(ZoneInfo(timezone)).year
    window = _annual_window(settings, year, timezone)
    if not reminders and now < window.end:
        return _annual_window(settings, year - 1, timezone)
    return window


def _eligible_accounts(
    settings: Settings, now: datetime, timezones: set[str], *, reminders: bool
) -> ColumnElement[bool]:
    """Skip completed accounts and closed reminder windows before taking locks."""
    timezone = func.coalesce(City.timezone, settings.notification_default_timezone)
    cohorts = []
    for zone in sorted(timezones):
        window = _job_window(settings, now, zone, reminders=reminders)
        if reminders and not window.start <= now < window.end:
            continue
        checks = [
            timezone == zone,
            User.created_at < window.start,
            or_(
                User.status_confirmed_at.is_(None),
                User.status_confirmed_at < window.start,
            ),
        ]
        if reminders:
            sent = (
                User.status_final_reminder_year
                if now >= window.final_reminder
                else User.status_opening_reminder_year
            )
            checks.append(sent.is_distinct_from(window.last_day.year))
        cohorts.append(and_(*checks))
    return or_(false(), *cohorts)


async def process_annual_status(
    sessions: async_sessionmaker[AsyncSession], settings: Settings, *, reminders: bool
) -> None:
    """Process accounts in separate transactions to share the role lock order."""
    now = clock.now()
    async with sessions() as session:
        timezones = {settings.notification_default_timezone}
        timezones.update(await session.scalars(select(City.timezone).distinct()))
    candidates = (
        select(User.id)
        .outerjoin(City, User.city_id == City.id)
        .where(
            User.anonymized_at.is_(None),
            User.account_type.in_(INACTIVE_TYPE),
            _eligible_accounts(settings, now, timezones, reminders=reminders),
        )
        .order_by(User.id)
        .limit(settings.job_batch_size)
    )
    after: UUID | None = None
    while True:
        query = candidates
        if after is not None:
            query = query.where(User.id > after)
        async with sessions() as session:
            ids = (await session.scalars(query)).all()
        if not ids:
            return
        for user_id in ids:
            async with sessions() as session, session.begin():
                user = await session.get(User, user_id, with_for_update=True)
                if (
                    user is not None
                    and user.anonymized_at is None
                    and user.account_type in INACTIVE_TYPE
                ):
                    await _process_user(
                        session, user, settings, now, reminders=reminders
                    )
        after = ids[-1]


def register_annual_status_tasks(broker: AsyncBroker, settings: Settings) -> None:
    broker.register_task(
        _remind_annual_status,
        "campus.identity.annual_status.remind",
        schedule=[
            {
                "cron": settings.annual_status_reminders_cron,
                "schedule_id": "annual-status-reminders",
            }
        ],
    )
    broker.register_task(
        _transition_annual_status,
        "campus.identity.annual_status.transition",
        schedule=[
            {
                "cron": settings.annual_status_transitions_cron,
                "schedule_id": "annual-status-transitions",
            }
        ],
    )


async def _remind_annual_status(context: Annotated[Context, TaskiqDepends()]) -> None:
    resources: WorkerResources = context.state.resources
    await process_annual_status(resources.sessions, resources.settings, reminders=True)


async def _transition_annual_status(
    context: Annotated[Context, TaskiqDepends()],
) -> None:
    resources: WorkerResources = context.state.resources
    await process_annual_status(resources.sessions, resources.settings, reminders=False)
