"""Transient health marker for the configured text provider."""

from contextlib import suppress
from hashlib import sha256

from redis.asyncio import Redis
from redis.exceptions import RedisError

from campus.core.config import Settings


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
