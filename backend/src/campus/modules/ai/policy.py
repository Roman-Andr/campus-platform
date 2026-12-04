"""Resolve the quota defaults and the administrator's live overrides."""

from typing import Literal

from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import AI_MAX_DAILY_REQUESTS, AI_MAX_QUOTA_TOKENS, Settings
from campus.modules.ai.models import AiPolicyRow


class AiPolicy(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)

    enabled: bool
    daily_requests: int = Field(gt=0, le=AI_MAX_DAILY_REQUESTS)
    daily_tokens: int = Field(gt=0, le=AI_MAX_QUOTA_TOKENS)
    monthly_tokens: int = Field(gt=0, le=AI_MAX_QUOTA_TOKENS)
    embedding_reserve: int = Field(ge=0, le=AI_MAX_QUOTA_TOKENS)


async def policy_row(
    session: AsyncSession, *, lock: Literal["read", "write"] | None = None
) -> AiPolicyRow:
    return await session.get_one(
        AiPolicyRow,
        1,
        with_for_update={"read": True} if lock == "read" else lock == "write",
    )


async def ai_enabled(session: AsyncSession) -> bool:
    return (await policy_row(session)).enabled


def effective_policy(row: AiPolicyRow, settings: Settings) -> AiPolicy:
    return AiPolicy(
        enabled=row.enabled,
        daily_requests=row.daily_requests or settings.ai_daily_requests,
        daily_tokens=row.daily_tokens or settings.ai_daily_tokens,
        monthly_tokens=row.monthly_tokens or settings.ai_monthly_tokens,
        embedding_reserve=(
            row.embedding_reserve
            if row.embedding_reserve is not None
            else settings.ai_embedding_reserve_tokens
        ),
    )
