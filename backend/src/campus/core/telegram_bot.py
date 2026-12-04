"""Transport and shared send limits for the Telegram Bot API."""

import asyncio
from hashlib import sha256
from http import HTTPStatus
from typing import Any, cast

import httpx2
from redis.asyncio import Redis

from campus.core.config import Settings

# Atomically reserve one send slot across API, polling and worker processes.
# Expiring keys keep the rate limiter bounded to recent traffic.
_RESERVE_SEND = """
local wait = math.max(redis.call('PTTL', KEYS[1]), redis.call('PTTL', KEYS[2]),
                      redis.call('PTTL', KEYS[3]))
if wait > 0 then return wait end
redis.call('SET', KEYS[1], '1', 'PX', ARGV[1])
redis.call('SET', KEYS[2], '1', 'PX', ARGV[2])
return 0
"""
_COOLDOWN = """
if redis.call('TTL', KEYS[1]) < tonumber(ARGV[1]) then
    redis.call('SET', KEYS[1], '1', 'EX', ARGV[1])
end
return 1
"""


class TelegramTemporaryError(Exception):
    """The operation may succeed on a later attempt."""


class TelegramRejectedError(Exception):
    """Telegram rejected an operation permanently."""

    def __init__(self, status: int) -> None:
        self.status = status
        super().__init__(f"Telegram Bot API status {status}")


class TelegramRateLimitError(TelegramTemporaryError):
    def __init__(self, retry_after: int) -> None:
        self.retry_after = retry_after
        super().__init__("Telegram send rate limited")


class TelegramBotApi:
    def __init__(
        self, settings: Settings, *, transport: httpx2.AsyncBaseTransport | None = None
    ) -> None:
        self.settings = settings
        self.transport = transport

    async def request(
        self, method: str, payload: dict[str, Any], *, poll_timeout: int = 0
    ) -> Any:
        settings = self.settings
        token = settings.telegram_bot_token
        if token is None:
            raise TelegramRejectedError(HTTPStatus.UNAUTHORIZED)
        proxy = settings.telegram_bot_proxy
        base = str(settings.telegram_bot_api_url).rstrip("/")
        url = f"{base}/bot{token.get_secret_value()}/{method}"
        try:
            async with httpx2.AsyncClient(
                timeout=settings.telegram_bot_timeout + poll_timeout,
                proxy=proxy.get_secret_value() if proxy else None,
                transport=self.transport,
                trust_env=False,
            ) as client:
                response = await client.post(url, json=payload)
        except httpx2.HTTPError:
            # The exception's request URL contains the bot credential.
            raise TelegramTemporaryError("Telegram transport failed") from None
        try:
            body = response.json()
        except ValueError:
            body = {}
        body = body if isinstance(body, dict) else {}
        if response.is_success and body.get("ok") is True:
            return body.get("result")
        status = body.get("error_code")
        if not isinstance(status, int) or not response.is_success:
            status = response.status_code
        if status == HTTPStatus.TOO_MANY_REQUESTS:
            params = body.get("parameters")
            retry_after = (
                params.get("retry_after") if isinstance(params, dict) else None
            )
            raise TelegramRateLimitError(
                retry_after if isinstance(retry_after, int) and retry_after > 0 else 1
            )
        if (
            status == HTTPStatus.REQUEST_TIMEOUT
            or status >= HTTPStatus.INTERNAL_SERVER_ERROR
        ):
            raise TelegramTemporaryError(f"Telegram Bot API status {status}")
        raise TelegramRejectedError(status)

    async def send(
        self, chat_id: int, text: str, *, button: dict[str, str] | None = None
    ) -> None:
        settings = self.settings
        if settings.redis_url is None or settings.telegram_bot_token is None:
            raise TelegramTemporaryError("Telegram send rate limiter is unconfigured")
        bot_id = settings.telegram_bot_token.get_secret_value().split(":", 1)[0]
        namespace = sha256(bot_id.encode()).hexdigest()[:16]
        key = f"campus:telegram:{{{namespace}}}"
        keys = (f"{key}:global", f"{key}:chat:{chat_id}", f"{key}:cooldown")
        interval_ms = (1000 + settings.telegram_bot_messages_per_second - 1) // (
            settings.telegram_bot_messages_per_second
        )
        payload: dict[str, Any] = {"chat_id": chat_id, "text": text[:4096]}
        if button is not None:
            payload["reply_markup"] = {"inline_keyboard": [[button]]}
        async with Redis.from_url(settings.redis_url.get_secret_value()) as redis:
            try:
                async with asyncio.timeout(settings.telegram_bot_timeout):
                    # Redis reports when the next slot can be reserved.
                    while wait := cast(  # noqa: ASYNC110
                        "int",
                        await redis.eval(  # type: ignore[misc]
                            _RESERVE_SEND,
                            len(keys),
                            *keys,
                            interval_ms,
                            settings.telegram_bot_chat_interval_ms,
                        ),
                    ):
                        await asyncio.sleep(wait / 1000)
            except TimeoutError:
                raise TelegramTemporaryError(
                    "Waiting for a Telegram send slot"
                ) from None
            try:
                await self.request("sendMessage", payload)
            except TelegramRateLimitError as error:
                await redis.eval(_COOLDOWN, 1, keys[2], error.retry_after)  # type: ignore[misc]
                raise
