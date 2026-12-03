"""Short PostgreSQL transactions reserve capacity and reconcile usage."""

from dataclasses import dataclass
from datetime import date
from uuid import UUID
from zoneinfo import ZoneInfo

from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.web import ProblemError
from campus.modules.ai.models import DailyUsage, MonthlyUsage
from campus.modules.ai.problems import AI_QUOTA_EXCEEDED
from campus.modules.identity import Role, RoleAssignment
from campus.modules.notifications import notify, user_timezone

QUOTA_WARNING = N_("AI usage has reached {percent}% of the monthly quota.")


class AiUsage(BaseModel):
    day: date
    month: date
    daily_requests_remaining: int
    daily_tokens_remaining: int
    monthly_chat_tokens_remaining: int
    monthly_embedding_tokens_remaining: int


@dataclass(frozen=True, slots=True)
class Window:
    user_id: UUID
    day: date
    month: date


@dataclass(frozen=True, slots=True)
class Reservation:
    window: Window
    tokens: int
    output_tokens: int
    embedding: bool


async def _window(session: AsyncSession, user_id: UUID, settings: Settings) -> Window:
    zone = ZoneInfo(await user_timezone(session, user_id, settings))
    now = clock.now()
    return Window(user_id, now.astimezone(zone).date(), now.date().replace(day=1))


def _remaining(
    window: Window,
    daily: DailyUsage | None,
    monthly: MonthlyUsage | None,
    settings: Settings,
) -> AiUsage:
    chat = monthly.chat_tokens + monthly.chat_reserved if monthly else 0
    embeddings = monthly.embedding_tokens + monthly.embedding_reserved if monthly else 0
    total_left = max(0, settings.ai_monthly_tokens - chat - embeddings)
    return AiUsage(
        day=window.day,
        month=window.month,
        daily_requests_remaining=max(
            0, settings.ai_daily_requests - (daily.requests if daily else 0)
        ),
        daily_tokens_remaining=max(
            0,
            settings.ai_daily_tokens
            - (daily.tokens + daily.reserved_tokens if daily else 0),
        ),
        monthly_chat_tokens_remaining=max(
            0,
            min(
                total_left,
                settings.ai_monthly_tokens
                - settings.ai_embedding_reserve_tokens
                - chat,
            ),
        ),
        monthly_embedding_tokens_remaining=total_left,
    )


async def read_usage(
    session: AsyncSession, user_id: UUID, settings: Settings
) -> AiUsage:
    window = await _window(session, user_id, settings)
    daily = await session.get(DailyUsage, (window.user_id, window.day))
    monthly = await session.get(MonthlyUsage, window.month)
    return _remaining(window, daily, monthly, settings)


async def reserve(
    session: AsyncSession,
    user_id: UUID,
    settings: Settings,
    input_tokens: int,
    *,
    embedding: bool,
) -> Reservation:
    window = await _window(session, user_id, settings)
    # Every writer locks the service row before the user row.
    await session.execute(
        insert(MonthlyUsage).values(month=window.month).on_conflict_do_nothing()
    )
    monthly = await session.get_one(MonthlyUsage, window.month, with_for_update=True)
    await session.execute(
        insert(DailyUsage)
        .values(user_id=window.user_id, day=window.day)
        .on_conflict_do_nothing()
    )
    daily = await session.get_one(
        DailyUsage, (window.user_id, window.day), with_for_update=True
    )
    left = _remaining(window, daily, monthly, settings)
    monthly_left = (
        left.monthly_embedding_tokens_remaining
        if embedding
        else left.monthly_chat_tokens_remaining
    )
    token_room = min(left.daily_tokens_remaining, monthly_left)
    minimum_tokens = input_tokens if embedding else input_tokens + 1
    if left.daily_requests_remaining == 0 or token_room < minimum_tokens:
        raise ProblemError(AI_QUOTA_EXCEEDED)
    output_tokens = (
        0
        if embedding
        else min(settings.ai_max_output_tokens, token_room - input_tokens)
    )
    tokens = input_tokens + output_tokens
    daily.requests += 1
    daily.reserved_tokens += tokens
    if embedding:
        monthly.embedding_reserved += tokens
    else:
        monthly.chat_reserved += tokens
    return Reservation(window, tokens, output_tokens, embedding)


async def settle(
    session: AsyncSession,
    settings: Settings,
    reservation: Reservation,
    actual: int | None,
) -> None:
    """Replace the estimate with measured usage. None means nothing was sent."""
    window = reservation.window
    monthly = await session.get_one(MonthlyUsage, window.month, with_for_update=True)
    daily = await session.get_one(
        DailyUsage, (window.user_id, window.day), with_for_update=True
    )
    daily.reserved_tokens -= reservation.tokens
    if reservation.embedding:
        monthly.embedding_reserved -= reservation.tokens
        monthly.embedding_tokens += actual or 0
    else:
        monthly.chat_reserved -= reservation.tokens
        monthly.chat_tokens += actual or 0
    if actual is None:
        daily.requests -= 1
        return
    daily.tokens += actual
    if (
        not monthly.alerted
        and (monthly.chat_tokens + monthly.embedding_tokens) * 100
        >= settings.ai_monthly_tokens * settings.ai_monthly_alert_percent
    ):
        administrators = set(
            await session.scalars(
                select(RoleAssignment.user_id).where(
                    RoleAssignment.role == Role.ADMINISTRATOR
                )
            )
        )
        if administrators:
            notify(
                session,
                administrators,
                "ai.quota_warning",
                {
                    "month": window.month.isoformat(),
                    "percent": settings.ai_monthly_alert_percent,
                },
                QUOTA_WARNING,
                message_params={"percent": settings.ai_monthly_alert_percent},
                important=True,
            )
            monthly.alerted = True
