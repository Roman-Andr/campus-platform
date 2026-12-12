"""Bounded, content-free duplicate suppression for temporary replies."""

from hmac import digest
from math import ceil
from typing import cast
from uuid import UUID

from redis.asyncio import Redis
from redis.exceptions import RedisError

from campus.core.config import Settings
from campus.core.web import ProblemError
from campus.core.web.pagination import cursor_key
from campus.modules.ai.problems import AI_UNAVAILABLE

# Return zero for an active duplicate, one for available/accepted, or the
# negative wait until the oldest entry expires. Peek does not write.
_ADMIT = """
local t = redis.call('TIME')
local now = tonumber(t[1]) * 1000 + math.floor(tonumber(t[2]) / 1000)
local member = ARGV[1]
local present = redis.call('ZSCORE', KEYS[1], member)
if present and tonumber(present) > now then return 0 end
if ARGV[4] == 'peek' then return 1 end
redis.call('ZREMRANGEBYSCORE', KEYS[1], '-inf', now)
if redis.call('ZCARD', KEYS[1]) >= tonumber(ARGV[3]) then
    local first = redis.call('ZRANGE', KEYS[1], 0, 0, 'WITHSCORES')
    return now - tonumber(first[2])
end
local ttl = tonumber(ARGV[2])
redis.call('ZADD', KEYS[1], now + ttl, member)
if redis.call('PTTL', KEYS[1]) < ttl then
    redis.call('PEXPIRE', KEYS[1], ttl)
end
return 1
"""


def retry_bucket(settings: Settings, user_id: UUID) -> str:
    owner = digest(
        cursor_key(settings), f"temporary-owner:{user_id}".encode(), "sha256"
    )
    return f"assistant:temporary:{owner.hex()}"


async def retry_admission(
    redis: Redis,
    settings: Settings,
    user_id: UUID,
    request_id: UUID,
    *,
    reserve: bool,
) -> int:
    member = digest(
        cursor_key(settings),
        f"temporary-request:{user_id}:{request_id}".encode(),
        "sha256",
    )
    try:
        return cast(
            "int",
            await redis.eval(
                _ADMIT,
                1,
                retry_bucket(settings, user_id),
                member.hex(),
                ceil(settings.assistant_temporary_retry_ttl.total_seconds() * 1000),
                settings.assistant_temporary_retry_limit,
                "reserve" if reserve else "peek",
            ),
        )
    except RedisError:
        raise ProblemError(AI_UNAVAILABLE) from None
