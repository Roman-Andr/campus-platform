"""Short PostgreSQL transactions reserve capacity and reconcile usage."""

from dataclasses import dataclass
from datetime import date, datetime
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
from campus.modules.ai.models import (
    DailyUsage,
    MonthlyUsage,
    RequestCharge,
    ServiceDailyUsage,
)
from campus.modules.ai.policy import AiPolicy, effective_policy, policy_row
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
    translation_available: bool = False


@dataclass(frozen=True, slots=True)
class Window:
    user_id: UUID | None
    day: date
    month: date
    requested_at: datetime


@dataclass(frozen=True, slots=True)
class Reservation:
    window: Window
    tokens: int
    output_tokens: int
    embedding: bool
    local: bool = False


async def _window(
    session: AsyncSession, user_id: UUID | None, settings: Settings
) -> Window:
    now = clock.now()
    utc_day = now.date()
    day = utc_day
    if user_id is not None:
        zone = ZoneInfo(await user_timezone(session, user_id, settings))
        day = now.astimezone(zone).date()
    return Window(user_id, day, utc_day.replace(day=1), now)


def _monthly_room(monthly: MonthlyUsage | None, policy: AiPolicy) -> tuple[int, int]:
    chat = monthly.chat_tokens + monthly.chat_reserved if monthly else 0
    embeddings = monthly.embedding_tokens + monthly.embedding_reserved if monthly else 0
    total_left = max(0, policy.monthly_tokens - chat - embeddings)
    chat_left = max(
        0, min(total_left, policy.monthly_tokens - policy.embedding_reserve - chat)
    )
    return chat_left, total_left


async def service_embeddings_available(
    session: AsyncSession, settings: Settings
) -> bool:
    policy = effective_policy(await policy_row(session), settings)
    if not policy.enabled or settings.ai_embedding_local:
        return policy.enabled
    monthly = await session.get(MonthlyUsage, clock.now().date().replace(day=1))
    return _monthly_room(monthly, policy)[1] > 0


def _remaining(
    window: Window,
    daily: DailyUsage | None,
    monthly: MonthlyUsage | None,
    policy: AiPolicy,
) -> AiUsage:
    chat_left, embedding_left = _monthly_room(monthly, policy)
    return AiUsage(
        day=window.day,
        month=window.month,
        daily_requests_remaining=max(
            0, policy.daily_requests - (daily.requests if daily else 0)
        ),
        daily_tokens_remaining=max(
            0,
            policy.daily_tokens
            - (daily.tokens + daily.reserved_tokens if daily else 0),
        ),
        monthly_chat_tokens_remaining=chat_left,
        monthly_embedding_tokens_remaining=embedding_left,
    )


async def read_usage(
    session: AsyncSession, user_id: UUID, settings: Settings
) -> AiUsage:
    window = await _window(session, user_id, settings)
    daily = await session.get(DailyUsage, (window.user_id, window.day))
    monthly = await session.get(MonthlyUsage, window.month)
    policy = effective_policy(await policy_row(session), settings)
    return _remaining(window, daily, monthly, policy)


async def _reserve_request(
    session: AsyncSession, window: Window, policy: AiPolicy
) -> DailyUsage | None:
    if window.user_id is None:
        return None
    await session.execute(
        insert(DailyUsage)
        .values(user_id=window.user_id, day=window.day)
        .on_conflict_do_nothing()
    )
    daily = await session.get_one(
        DailyUsage, (window.user_id, window.day), with_for_update=True
    )
    if daily.requests >= policy.daily_requests:
        raise ProblemError(AI_QUOTA_EXCEEDED)
    daily.requests += 1
    return daily


async def reserve(  # noqa: PLR0913 - reservation inputs and effective policy
    session: AsyncSession,
    user_id: UUID | None,
    settings: Settings,
    policy: AiPolicy,
    input_tokens: int,
    *,
    embedding: bool,
    local: bool = False,
) -> Reservation:
    window = await _window(session, user_id, settings)
    if local:
        await _reserve_request(session, window, policy)
        return Reservation(window, input_tokens, 0, embedding, local=True)
    # Every writer locks the service row before the user row.
    await session.execute(
        insert(MonthlyUsage).values(month=window.month).on_conflict_do_nothing()
    )
    monthly = await session.get_one(MonthlyUsage, window.month, with_for_update=True)
    chat_left, embedding_left = _monthly_room(monthly, policy)
    token_room = embedding_left if embedding else chat_left
    daily = await _reserve_request(session, window, policy)
    if daily is not None:
        token_room = min(
            token_room, policy.daily_tokens - daily.tokens - daily.reserved_tokens
        )
    minimum_tokens = input_tokens if embedding else input_tokens + 1
    if token_room < minimum_tokens:
        raise ProblemError(AI_QUOTA_EXCEEDED)
    output_tokens = (
        0
        if embedding
        else min(settings.ai_max_output_tokens, token_room - input_tokens)
    )
    tokens = input_tokens + output_tokens
    if daily is not None:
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
    split: tuple[int, int] = (0, 0),
) -> None:
    """Replace the estimate with measured usage. None means nothing was sent."""
    window = reservation.window
    if actual is not None:
        input_tokens, output_tokens = split
        session.add(
            RequestCharge(
                requested_at=window.requested_at,
                embedding=reservation.embedding,
                local=reservation.local,
                input_tokens=input_tokens,
                output_tokens=output_tokens,
                unallocated_tokens=actual - input_tokens - output_tokens,
            )
        )
    if reservation.local:
        if actual is None and window.user_id is not None:
            daily = await session.get_one(
                DailyUsage, (window.user_id, window.day), with_for_update=True
            )
            daily.requests -= 1
        return

    policy = effective_policy(await policy_row(session, lock="read"), settings)
    monthly = await session.get_one(MonthlyUsage, window.month, with_for_update=True)
    if window.user_id is not None:
        daily = await session.get_one(
            DailyUsage, (window.user_id, window.day), with_for_update=True
        )
        daily.reserved_tokens -= reservation.tokens
        if actual is None:
            daily.requests -= 1
        else:
            daily.tokens += actual
    if reservation.embedding:
        monthly.embedding_reserved -= reservation.tokens
        monthly.embedding_tokens += actual or 0
    else:
        monthly.chat_reserved -= reservation.tokens
        monthly.chat_tokens += actual or 0
    if actual is None:
        return
    if actual:
        tokens = {
            "chat_tokens": 0 if reservation.embedding else actual,
            "embedding_tokens": actual if reservation.embedding else 0,
        }
        await session.execute(
            insert(ServiceDailyUsage)
            .values(day=window.requested_at.date(), **tokens)
            .on_conflict_do_update(
                index_elements=[ServiceDailyUsage.day],
                set_={
                    "chat_tokens": ServiceDailyUsage.chat_tokens
                    + tokens["chat_tokens"],
                    "embedding_tokens": (
                        ServiceDailyUsage.embedding_tokens + tokens["embedding_tokens"]
                    ),
                },
            )
        )
    await warn_if_needed(session, monthly, policy, settings.ai_monthly_alert_percent)


async def warn_if_needed(
    session: AsyncSession, monthly: MonthlyUsage, policy: AiPolicy, threshold: int
) -> None:
    if (
        not monthly.alerted
        and (monthly.chat_tokens + monthly.embedding_tokens) * 100
        >= policy.monthly_tokens * threshold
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
                    "month": monthly.month.isoformat(),
                    "percent": threshold,
                },
                QUOTA_WARNING,
                message_params={"percent": threshold},
                important=True,
            )
            monthly.alerted = True
