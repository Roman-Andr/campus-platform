"""Transient health marker for the configured text provider."""

from contextlib import suppress
from hashlib import sha256
from uuid import UUID

from redis.asyncio import Redis
from redis.exceptions import RedisError
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Settings
from campus.core.web import ProblemError
from campus.modules.ai.policy import policy_row
from campus.modules.ai.problems import (
    AI_CONSENT_REQUIRED,
    AI_QUOTA_EXCEEDED,
    AI_UNAVAILABLE,
)
from campus.modules.ai.usage import AiUsage
from campus.modules.identity import ai_provider_allowed


class TextProviderHealth:
    def __init__(self, redis: Redis, settings: Settings) -> None:
        model = sha256(settings.ai_model.strip().encode()).hexdigest()
        self._key = f"ai:text:unavailable:{model}"
        self._redis = redis
        self._cooldown = settings.ai_provider_cooldown_seconds

    async def available(self) -> bool:
        return not await self._redis.exists(self._key)

    async def mark_unavailable(self) -> None:
        # Health bookkeeping must preserve the original provider error.
        with suppress(RedisError):
            await self._redis.set(self._key, "1", ex=self._cooldown)


async def check_text_available(
    session: AsyncSession,
    user_id: UUID,
    settings: Settings,
    usage: AiUsage,
    health: TextProviderHealth,
) -> None:
    if not settings.ai_model.strip() or not (await policy_row(session)).enabled:
        raise ProblemError(AI_UNAVAILABLE)
    if not await ai_provider_allowed(session, user_id):
        raise ProblemError(AI_CONSENT_REQUIRED)
    if not min(
        usage.daily_requests_remaining,
        usage.daily_tokens_remaining,
        usage.monthly_chat_tokens_remaining,
    ):
        raise ProblemError(AI_QUOTA_EXCEEDED)
    if not await health.available():
        raise ProblemError(AI_UNAVAILABLE)
