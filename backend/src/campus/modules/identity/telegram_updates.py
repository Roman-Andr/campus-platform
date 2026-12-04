"""Process authenticated Telegram updates over webhooks or development polling."""

import asyncio
from hmac import compare_digest
from http import HTTPStatus
from typing import Annotated, Any

import structlog
from fastapi import APIRouter, Header, Request, Response
from pydantic import TypeAdapter, ValidationError
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from campus.core import clock
from campus.core.config import Settings
from campus.core.i18n import N_, negotiate, translate
from campus.core.telegram_bot import (
    TelegramBotApi,
    TelegramRateLimitError,
    TelegramRejectedError,
    TelegramTemporaryError,
)
from campus.core.web import ProblemError, ProblemType
from campus.modules.identity.models import TelegramBotUpdateReceipt
from campus.modules.identity.telegram_bot import (
    LINK_STOPPED,
    TelegramUpdate,
    bot_enabled,
    start_bot,
    stop_bot,
)

logger = structlog.get_logger(__name__)
WEBHOOK_TEMPORARY_FAILURE = ProblemType(
    "telegram_webhook_temporary_failure",
    503,
    N_("Telegram update processing is temporarily unavailable"),
)
WEBHOOK_UNAUTHORIZED = ProblemType(
    "telegram_webhook_unauthorized", 401, N_("Invalid Telegram webhook secret")
)

# This endpoint belongs to Telegram's integration contract, outside the
# Campus client-version and idempotency protocol. update_id deduplicates it.
telegram_webhook_router = APIRouter(include_in_schema=False)
_updates_adapter = TypeAdapter(list[TelegramUpdate])


async def process_update(
    session: AsyncSession, update: TelegramUpdate, api: TelegramBotApi
) -> None:
    message = update.message
    if message is None or message.chat.type != "private" or message.sender is None:
        return
    fields = message.text.split(maxsplit=1)
    if not fields:
        return
    command, _, target = fields[0].partition("@")
    settings = api.settings
    if command not in ("/start", "/stop") or (
        target and target.lower() != (settings.telegram_bot_username or "").lower()
    ):
        return
    receipt = await session.scalar(
        insert(TelegramBotUpdateReceipt)
        .values(
            update_id=update.update_id,
            expires_at=clock.now() + settings.telegram_bot_update_retention,
        )
        .on_conflict_do_nothing()
        .returning(TelegramBotUpdateReceipt.update_id)
    )
    if receipt is None:
        return
    chat_id = message.chat.id
    sender = message.sender
    locale = negotiate(sender.language_code, settings.default_locale)
    if command == "/stop":
        await stop_bot(session, sender.id, chat_id)
        reply = translate(LINK_STOPPED, locale)
    else:
        result = await start_bot(
            session, fields[1] if len(fields) > 1 else "", sender, chat_id, locale
        )
        if isinstance(result, tuple):
            template, code = result
            reply = translate(template, locale, code=code)
        else:
            reply = translate(result, locale)
    try:
        await api.send(chat_id, reply)
    except TelegramRejectedError as error:
        if error.status != HTTPStatus.FORBIDDEN:
            logger.warning("telegram_command_reply_rejected", status=error.status)
    except TelegramTemporaryError:
        if command != "/stop":
            raise
        # Disconnect even when Telegram cannot acknowledge the command.
        logger.warning("telegram_stop_reply_failed")


@telegram_webhook_router.post("/telegram/webhook", status_code=204)
async def telegram_webhook(
    request: Request,
    update: TelegramUpdate,
    secret: Annotated[
        str | None, Header(alias="X-Telegram-Bot-Api-Secret-Token")
    ] = None,
) -> Response:
    settings: Settings = request.app.state.settings
    expected = settings.telegram_webhook_secret
    if (
        not bot_enabled(settings)
        or settings.telegram_bot_mode != "webhook"
        or expected is None
        or secret is None
        or not compare_digest(secret.encode(), expected.get_secret_value().encode())
    ):
        raise ProblemError(WEBHOOK_UNAUTHORIZED)
    sessions: async_sessionmaker[AsyncSession] | None = (
        request.app.state.session_factory
    )
    if sessions is None:
        raise ProblemError(WEBHOOK_TEMPORARY_FAILURE)
    async with sessions() as session, session.begin():
        try:
            await process_update(session, update, TelegramBotApi(settings))
        except TelegramTemporaryError:
            raise ProblemError(WEBHOOK_TEMPORARY_FAILURE) from None
    return Response(status_code=204)


async def poll_updates(
    sessions: async_sessionmaker[AsyncSession], api: TelegramBotApi
) -> None:
    """A single development process polls with an offset after each commit."""
    settings = api.settings
    offset = 0
    while True:
        try:
            raw = await api.request(
                "getUpdates",
                {
                    "offset": offset,
                    "timeout": settings.telegram_bot_poll_timeout,
                    "allowed_updates": ["message"],
                },
                poll_timeout=settings.telegram_bot_poll_timeout,
            )
            for entry in _poll_entries(raw):
                async with sessions() as session, session.begin():
                    await process_update(session, entry, api)
                offset = entry.update_id + 1
        except TelegramRateLimitError as error:
            await asyncio.sleep(error.retry_after)
        except TelegramTemporaryError:
            await asyncio.sleep(settings.job_retry_base_delay.total_seconds())


def _poll_entries(raw: Any) -> list[TelegramUpdate]:
    try:
        return _updates_adapter.validate_python(raw)
    except ValidationError:
        raise TelegramTemporaryError("Invalid Telegram polling response") from None
