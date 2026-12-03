"""Administrator controls and the AI gateway's service-wide usage report."""

from datetime import date, timedelta
from typing import Annotated

from fastapi import Depends, Query, Request, Response
from pydantic import BaseModel
from sqlalchemy import and_, select

from campus.core import clock
from campus.core.audit import record_action
from campus.core.i18n import N_
from campus.core.web import DbSession, Problem, ProblemError, ProblemType, api_router
from campus.modules.ai.gateway import configured_model
from campus.modules.ai.models import MonthlyUsage, ServiceDailyUsage
from campus.modules.ai.policy import AiPolicy, effective_policy, policy_row
from campus.modules.ai.usage import warn_if_needed
from campus.modules.identity import Permissions, Role, require_roles

router = api_router(
    prefix="/ai/settings",
    tags=["AI admin"],
    dependencies=[Depends(require_roles(Role.ADMINISTRATOR))],
)

STALE = ProblemType(
    "ai-settings-stale", 409, N_("AI settings have changed. Reload and try again.")
)
INVALID_RESERVE = ProblemType(
    "ai-invalid-embedding-reserve",
    422,
    N_("The embedding reserve must not exceed the monthly quota."),
)


class AiDailySpend(BaseModel):
    day: date
    chat_tokens: int
    embedding_tokens: int


class AiSettingsReport(BaseModel):
    version: int
    policy: AiPolicy
    chat_provider: str | None
    chat_model: str | None
    embedding_provider: str | None
    embedding_model: str | None
    month: date
    resets_on: date
    chat_tokens: int
    embedding_tokens: int
    quota_percent: float
    alert_percent: int
    warning_sent: bool
    monthly_exhausted: bool
    chat_quota_exhausted: bool
    daily: list[AiDailySpend]


@router.get("")
async def get_admin_ai_settings(
    request: Request, response: Response, session: DbSession
) -> AiSettingsReport:
    response.headers["Cache-Control"] = "private, no-store"
    settings = request.app.state.settings
    row = await policy_row(session, lock="read")
    policy = effective_policy(row, settings)
    month = clock.now().date().replace(day=1)
    resets_on = (month + timedelta(days=31)).replace(day=1)
    # Read the monthly and daily counters from the same PostgreSQL snapshot.
    rows = (
        await session.execute(
            select(MonthlyUsage, ServiceDailyUsage)
            .outerjoin(
                ServiceDailyUsage,
                and_(ServiceDailyUsage.day >= month, ServiceDailyUsage.day < resets_on),
            )
            .where(MonthlyUsage.month == month)
            .order_by(ServiceDailyUsage.day)
        )
    ).all()
    monthly = rows[0][0] if rows else None
    chat = monthly.chat_tokens if monthly else 0
    embeddings = monthly.embedding_tokens if monthly else 0
    chat_provider, chat_model = configured_model(settings.ai_model)
    embedding_provider, embedding_model = configured_model(settings.ai_embedding_model)
    return AiSettingsReport(
        version=row.version,
        policy=policy,
        chat_provider=chat_provider,
        chat_model=chat_model,
        embedding_provider=embedding_provider,
        embedding_model=embedding_model,
        month=month,
        resets_on=resets_on,
        chat_tokens=chat,
        embedding_tokens=embeddings,
        quota_percent=(chat + embeddings) * 100 / policy.monthly_tokens,
        alert_percent=settings.ai_monthly_alert_percent,
        warning_sent=monthly.alerted if monthly else False,
        monthly_exhausted=chat + embeddings >= policy.monthly_tokens,
        chat_quota_exhausted=chat >= policy.monthly_tokens - policy.embedding_reserve,
        daily=[
            AiDailySpend(
                day=day.day,
                chat_tokens=day.chat_tokens,
                embedding_tokens=day.embedding_tokens,
            )
            for _, day in rows
            if day is not None
        ],
    )


def _audit_fields(policy: AiPolicy) -> dict[str, bool | int]:
    return {
        "enabled": policy.enabled,
        "daily_requests": policy.daily_requests,
        "daily_user_quota": policy.daily_tokens,
        "monthly_service_quota": policy.monthly_tokens,
        "embedding_reserve": policy.embedding_reserve,
    }


@router.put(
    "",
    status_code=204,
    responses={
        409: {
            "model": Problem,
            "description": "Stale AI settings (ai-settings-stale).",
        },
        422: {
            "model": Problem,
            "description": "Invalid AI settings or embedding reserve.",
        },
    },
)
async def update_admin_ai_settings(
    request: Request,
    session: DbSession,
    principal: Permissions,
    policy: AiPolicy,
    version: Annotated[int, Query(ge=0)],
) -> None:
    if policy.embedding_reserve > policy.monthly_tokens:
        raise ProblemError(INVALID_RESERVE)

    settings = request.app.state.settings
    row = await policy_row(session, lock="write")
    if row.version != version:
        raise ProblemError(STALE)
    before = effective_policy(row, settings)
    if policy == before:
        return
    for field, value in policy.model_dump().items():
        setattr(row, field, value)
    row.version += 1
    old, new = _audit_fields(before), _audit_fields(policy)
    changed = [field for field in new if old[field] != new[field]]
    await record_action(
        session,
        actor_id=principal.user_id,
        action="ai.settings.update",
        object_type="ai_settings",
        before={field: old[field] for field in changed},
        after={field: new[field] for field in changed},
    )
    if policy.monthly_tokens < before.monthly_tokens:
        month = clock.now().date().replace(day=1)
        monthly = await session.get(MonthlyUsage, month, with_for_update=True)
        if monthly is not None:
            await warn_if_needed(
                session, monthly, policy, settings.ai_monthly_alert_percent
            )
