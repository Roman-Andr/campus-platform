"""Delivery settings of a user and the policy applied before external channels.

The notification row is always stored: quiet hours, a disabled type and a
muted chat only suppress external delivery (the in-app feed stays complete).
Quiet hours use the wall clock of the user's city, read live from the
profile, so a city change applies without touching the settings row.
Important events bypass quiet hours. The explicit type and chat preferences
apply to every external delivery.
"""

from dataclasses import dataclass
from datetime import datetime, time
from typing import cast as type_cast
from uuid import UUID

from redis.asyncio import Redis
from sqlalchemy import String, cast, delete, func, select, text, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Locale, Settings, get_settings
from campus.core.timezones import in_local_interval
from campus.modules.identity import User
from campus.modules.notifications.models import (
    MutedChat,
    Notification,
    NotificationSettings,
)
from campus.modules.realtime import ChannelGrant, can_access, chat_channel
from campus.modules.university import City


@dataclass(frozen=True, slots=True)
class EffectiveSettings:
    """What applies to a user now, with the configured defaults filled in."""

    version: int
    disabled_types: frozenset[str]
    browser_disabled_types: frozenset[str]
    quiet_hours_enabled: bool
    quiet_hours_start: time
    quiet_hours_end: time
    muted_chats: frozenset[UUID]
    digest_in_app: bool = True
    digest_email: bool = True
    digest_email_locale: Locale = "ru"


def default_settings(settings: Settings) -> EffectiveSettings:
    """Settings of a user who has never changed them."""
    return EffectiveSettings(
        version=0,
        disabled_types=frozenset(),
        browser_disabled_types=frozenset(),
        quiet_hours_enabled=settings.notification_quiet_hours_enabled,
        quiet_hours_start=settings.notification_quiet_hours_start,
        quiet_hours_end=settings.notification_quiet_hours_end,
        muted_chats=frozenset(),
        digest_in_app=True,
        digest_email=True,
        digest_email_locale=settings.default_locale,
    )


async def effective_settings(
    session: AsyncSession, user_id: UUID, settings: Settings
) -> EffectiveSettings:
    """The stored settings of ``user_id`` or the configured defaults."""
    muted_chats = (
        select(func.array_agg(MutedChat.chat_id))
        .join(
            ChannelGrant,
            (ChannelGrant.user_id == MutedChat.user_id)
            & (ChannelGrant.channel == "chat:" + cast(MutedChat.chat_id, String)),
        )
        .where(MutedChat.user_id == user_id, ChannelGrant.revoked_at.is_(None))
        .scalar_subquery()
    )
    # Read the version and visible mutes from the same database snapshot.
    stored = (
        await session.execute(
            select(NotificationSettings, muted_chats).where(
                NotificationSettings.user_id == user_id
            )
        )
    ).one_or_none()
    if stored is None:
        return default_settings(settings)
    row, muted = stored
    return EffectiveSettings(
        version=row.version,
        disabled_types=frozenset(row.disabled_types),
        browser_disabled_types=frozenset(row.browser_disabled_types),
        quiet_hours_enabled=row.quiet_hours_enabled,
        quiet_hours_start=row.quiet_hours_start,
        quiet_hours_end=row.quiet_hours_end,
        muted_chats=frozenset(muted or ()),
        digest_in_app=row.digest_in_app,
        digest_email=row.digest_email,
        digest_email_locale=type_cast(
            "Locale", row.digest_email_locale or settings.default_locale
        ),
    )


async def lock_notification_settings(session: AsyncSession, user_id: UUID) -> None:
    """Serialize settings edits with chat access revocation, even at version zero."""
    await session.execute(
        text("SELECT pg_advisory_xact_lock(hashtextextended(:key, 0))"),
        {"key": f"notification-settings:{user_id}"},
    )


async def editable_settings(
    session: AsyncSession, user_id: UUID, settings: Settings
) -> tuple[NotificationSettings, bool]:
    """Lock and initialize settings for an update, even at version zero."""
    await lock_notification_settings(session, user_id)
    defaults = default_settings(settings)
    created = (
        await session.scalar(
            insert(NotificationSettings)
            .values(
                user_id=user_id,
                quiet_hours_enabled=defaults.quiet_hours_enabled,
                quiet_hours_start=defaults.quiet_hours_start,
                quiet_hours_end=defaults.quiet_hours_end,
            )
            .on_conflict_do_nothing()
            .returning(NotificationSettings.user_id)
        )
    ) is not None
    row = await session.get_one(NotificationSettings, user_id, with_for_update=True)
    return row, created


async def drop_chat_mute(session: AsyncSession, chat_id: UUID, user_id: UUID) -> None:
    """Remove a mute and advance its version in the transaction revoking access."""
    await lock_notification_settings(session, user_id)
    deleted = await session.scalar(
        delete(MutedChat)
        .where(MutedChat.user_id == user_id, MutedChat.chat_id == chat_id)
        .returning(MutedChat.chat_id)
    )
    if deleted is not None:
        await session.execute(
            update(NotificationSettings)
            .where(NotificationSettings.user_id == user_id)
            .values(version=NotificationSettings.version + 1)
        )


async def user_timezone(
    session: AsyncSession, user_id: UUID, settings: Settings
) -> str:
    """IANA zone of the user's city; the configured fallback until known."""
    timezone = await session.scalar(
        select(City.timezone)
        .join(User, User.city_id == City.id)
        .where(User.id == user_id)
    )
    return str(timezone or settings.notification_default_timezone)


def quiet_hours_active(
    moment: datetime, current: EffectiveSettings, timezone: str
) -> bool:
    """Whether ``moment`` falls into the user's quiet hours in ``timezone``."""
    return current.quiet_hours_enabled and in_local_interval(
        moment, current.quiet_hours_start, current.quiet_hours_end, timezone
    )


async def is_chat_member(session: AsyncSession, user_id: UUID, chat_id: UUID) -> bool:
    """Whether the user has an active realtime grant for the chat."""
    return await can_access(session, chat_channel(chat_id).name, user_id)


def muted_chat_id(notification: Notification) -> UUID | None:
    """The chat of a chat notification, if the payload names one."""
    raw = notification.params.get("chat_id")
    if raw is None:
        return None
    try:
        return UUID(str(raw))
    except ValueError:
        return None


async def external_delivery_allowed(
    session: AsyncSession,
    notification: Notification,
    *,
    settings: Settings | None = None,
    moment: datetime | None = None,
    browser: bool = False,
) -> bool:
    """Whether an external channel may send ``notification`` now.

    The feed row is already stored; this decision covers push, e-mail and
    other out-of-app providers. In-app realtime delivery does not call it.
    """
    settings = settings or get_settings()
    current = await effective_settings(session, notification.recipient_id, settings)
    if notification.type in current.disabled_types or (
        browser and notification.type in current.browser_disabled_types
    ):
        return False
    chat_id = muted_chat_id(notification)
    if chat_id is not None and chat_id in current.muted_chats:
        return False
    if notification.important:
        return True
    timezone = await user_timezone(session, notification.recipient_id, settings)
    return not quiet_hours_active(moment or clock.now(), current, timezone)


async def push_chat_allowed(
    session: AsyncSession, notification: Notification, settings: Settings
) -> bool:
    """Suppress push for inaccessible chats or chats open on any device."""
    chat_id = muted_chat_id(notification)
    if chat_id is None:
        return True
    if not await is_chat_member(session, notification.recipient_id, chat_id):
        return False
    if notification.important or settings.redis_url is None:
        return True

    from campus.modules.chat import chat_is_open  # noqa: PLC0415 - import cycle

    async with Redis.from_url(settings.redis_url.get_secret_value()) as redis:
        return not await chat_is_open(
            session,
            redis,
            chat_id=chat_id,
            user_id=notification.recipient_id,
            settings=settings,
        )
