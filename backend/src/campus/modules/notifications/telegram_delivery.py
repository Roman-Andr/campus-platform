"""Deliver saved notifications through the Telegram bot."""

from http import HTTPStatus
from typing import cast
from urllib.parse import urlencode
from uuid import UUID

import structlog
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Locale, Settings, get_settings
from campus.core.i18n import N_, translate
from campus.core.telegram_bot import TelegramBotApi, TelegramRejectedError
from campus.modules.identity import TelegramLink, User, bot_enabled, disconnect_bot
from campus.modules.notifications.delivery import register_channel
from campus.modules.notifications.models import Notification
from campus.modules.notifications.preferences import chat_delivery_allowed

logger = structlog.get_logger(__name__)
OPEN = N_("Open")
GENERIC = N_("You have a new Campus notification.")


def notification_url(settings: Settings, notification_id: UUID) -> str:
    if settings.telegram_main_mini_app or settings.telegram_mini_app_name:
        url = f"https://t.me/{settings.telegram_bot_username}"
        if settings.telegram_mini_app_name:
            url += f"/{settings.telegram_mini_app_name}"
        return f"{url}?startapp=n_{notification_id}"
    base = str(settings.telegram_web_app_url).rstrip("/")
    return f"{base}/#/notifications?{urlencode({'open': str(notification_id)})}"


@register_channel("telegram", cross_border=True)
async def deliver_telegram(
    session: AsyncSession, notification: Notification, _delivery_id: UUID
) -> None:
    settings = get_settings()
    if not bot_enabled(settings):
        return
    # The channel wrapper holds the recipient's consent lock through this
    # transaction. The user row also serializes deletion and Mini App edits.
    user = await session.get(
        User, notification.recipient_id, with_for_update=True, populate_existing=True
    )
    if user is None or user.anonymized_at or user.deletion_due_at:
        return
    await session.refresh(notification, attribute_names=["telegram_delivered"])
    if notification.telegram_delivered:
        return
    link = await session.scalar(
        select(TelegramLink).where(TelegramLink.user_id == user.id)
    )
    if (
        link is None
        or link.bot_chat_id is None
        or link.bot_linked_at is None
        or notification.created_at < link.bot_linked_at
        or not await chat_delivery_allowed(session, notification, settings)
    ):
        return
    locale = cast("Locale", link.bot_locale or settings.default_locale)
    text = notification.text.get(locale) or notification.text.get("en")
    try:
        await TelegramBotApi(settings).send(
            link.bot_chat_id,
            text or translate(GENERIC, locale),
            button={
                "text": translate(OPEN, locale),
                "url": notification_url(settings, notification.id),
            },
        )
    except TelegramRejectedError as error:
        if error.status == HTTPStatus.FORBIDDEN:
            await disconnect_bot(session, user.id)
        else:
            logger.warning("telegram_send_rejected", status=error.status)
    else:
        notification.telegram_delivered = True
