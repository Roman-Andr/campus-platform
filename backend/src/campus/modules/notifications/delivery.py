"""Validate events, persist inboxes, then fan out independently retried channels."""

from collections.abc import Awaitable, Callable
from datetime import datetime
from typing import Any
from uuid import UUID, uuid5

from pydantic import AwareDatetime, BaseModel, ConfigDict, Field
from sqlalchemy import exists, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import get_settings
from campus.core.event_dispatch import EventConsumers
from campus.core.i18n import N_, translate
from campus.core.jobs import JobInfo
from campus.core.outbox import OutboxMessage, outbox_handlers
from campus.modules.identity import Session
from campus.modules.notifications.events import (
    IMPORTANT_TYPES,
    PAGE_PUBLISHED,
    SAVED_SEARCH_MATCHES,
    WEEKLY_DIGEST,
)
from campus.modules.notifications.models import (
    GroupedEvent,
    Inbox,
    Notification,
    NotificationDispatch,
    PendingGroup,
    Reminder,
)
from campus.modules.notifications.preferences import (
    external_delivery_allowed,
    push_chat_allowed,
)

# A producer can only address explicit recipients. Payloads contain no fetched
# content; the owning domain authorizes recipients in its source transaction.
NOTIFICATION_TYPES = frozenset(
    {
        "ai.quota_warning",
        "reputation.badge_awarded",
        "listing.activity",
        SAVED_SEARCH_MATCHES,
        PAGE_PUBLISHED,
        "listing.cancelled",
        "listing.waitlist_joined",
        "listing.waitlist_cleared",
        "listing.waitlist_open",
        "listing.offer",
        "listing.offer_expired",
        "listing.purchase.conditions_changed",
        "listing.purchase.fixed",
        "listing.purchase.cancelled",
        "listing.purchase.reminder",
        "listing.purchase.withdrawal_requested",
        "listing.purchase.withdrawal_decided",
        "listing.purchase.payment",
        "listing.meeting.proposed",
        "listing.meeting.scheduled",
        "listing.meeting.rescheduled",
        "listing.meeting.reminder",
        "response.created",
        "booking.changed",
        "booking.offer",
        "booking.reminder",
        "status.changed",
        "message.received",
        "deadline.reminder",
        "moderation.decided",
        "identity.dormitory_renewal",
        "identity.affiliation_revoked",
        "moderation.hidden",
        "event.reminder",
        "return.reminder",
        "forum.topic_reply",
        "forum.comment_reply",
    }
)

IN_APP_ONLY_TYPES = frozenset({WEEKLY_DIGEST})
_INBOX_EVENT_TYPES = NOTIFICATION_TYPES | IN_APP_ONLY_TYPES

GROUP_RELEASE = "notifications.release_group"
GROUPED_MESSAGES = N_("New chat messages: {count}")
GROUPED_UPDATES = N_("Updates for this item: {count}")


class NotificationEvent(BaseModel):
    """Version 1 wire contract; event_id survives producer retries/replays.

    Legacy producers use the stable source delivery ID without event_id.
    Never put a message body, listing description or moderation evidence in
    params: channels send only an inbox reference, and clients fetch content
    from its owning API, which checks current access.
    """

    model_config = ConfigDict(extra="forbid")
    version: int = Field(default=1, ge=1, le=1)
    event_id: UUID | None = None
    recipients: set[UUID]
    type: str
    important: bool = False
    params: dict[str, Any]
    text: dict[str, str]
    occurred_at: AwareDatetime | None = None
    reminder_key: str | None = None
    reminder_revision: UUID | None = None


type EventValidator = Callable[[AsyncSession, NotificationEvent], Awaitable[bool]]
validators: dict[str, EventValidator] = {}


def register_validator(kind: str) -> Callable[[EventValidator], EventValidator]:
    """Let a producer recheck a mutable source before saving a notification."""
    if kind not in _INBOX_EVENT_TYPES:
        raise ValueError(f"Unknown notification type: {kind}")

    def decorator(validator: EventValidator) -> EventValidator:
        validators[kind] = validator
        return validator

    return decorator


source_consumers = EventConsumers(
    "notifications.send", "notifications.event", NotificationDispatch
)
notification_consumers = EventConsumers(
    "notifications.saved", "notifications.channel", NotificationDispatch
)


async def save_notification(session: AsyncSession, notification: Notification) -> None:
    """Allocate a feed sequence under the recipient lock, then queue the channels."""
    sequence = await session.scalar(
        update(Inbox)
        .where(Inbox.user_id == notification.recipient_id)
        .values(sequence=Inbox.sequence + 1)
        .returning(Inbox.sequence)
    )
    assert sequence is not None  # noqa: S101 - locked inbox
    notification.sequence = sequence
    session.add(notification)
    session.add(
        OutboxMessage(
            id=uuid5(notification.id, "saved"),
            topic="notifications.saved",
            payload={"notification_id": str(notification.id)},
            available_at=clock.now(),
        )
    )


async def group_event(
    session: AsyncSession, notification: Notification, object_id: UUID, now: datetime
) -> None:
    window = get_settings().notification_group_window
    occurred_at = notification.occurred_at
    group = await session.scalar(
        select(PendingGroup)
        .where(
            PendingGroup.recipient_id == notification.recipient_id,
            PendingGroup.type == notification.type,
            PendingGroup.object_id == object_id,
            PendingGroup.window_end > occurred_at,
            # A slightly older event may arrive after a newer one. It fits
            # if moving the start still leaves the newest member inside.
            PendingGroup.occurred_at
            - (PendingGroup.window_end - PendingGroup.window_start)
            < occurred_at,
        )
        .order_by(
            (PendingGroup.window_start <= occurred_at).desc(),
            PendingGroup.window_start.desc(),
        )
        .limit(1)
    )
    session.add(
        GroupedEvent(
            recipient_id=notification.recipient_id, event_id=notification.event_id
        )
    )
    if group is not None:
        group.event_count += 1
        if occurred_at < group.window_start:
            group.window_end = occurred_at + (group.window_end - group.window_start)
            group.window_start = occurred_at
        group.occurred_at = max(group.occurred_at, occurred_at)
        return

    session.add(
        PendingGroup(
            id=notification.id,
            recipient_id=notification.recipient_id,
            first_event_id=notification.event_id,
            type=notification.type,
            object_id=object_id,
            window_start=occurred_at,
            window_end=occurred_at + window,
            occurred_at=occurred_at,
            text=notification.text,
            params=notification.params,
            event_count=1,
        )
    )
    session.add(
        OutboxMessage(
            id=uuid5(notification.id, "release"),
            topic=GROUP_RELEASE,
            payload={
                "group_id": str(notification.id),
                "recipient_id": str(notification.recipient_id),
            },
            # Give a catch-up batch the same opportunity to join after an outage.
            available_at=max(now, occurred_at) + window,
        )
    )


@outbox_handlers.register(GROUP_RELEASE)
async def release_group(session: AsyncSession, job: JobInfo) -> None:
    # Intake and release both take the recipient lock before touching the group.
    recipient = UUID(job.payload["recipient_id"])
    if await session.get(Inbox, recipient, with_for_update=True) is None:
        return
    group = await session.get(PendingGroup, UUID(job.payload["group_id"]))
    if group is None:
        return
    text, params = group.text, group.params
    if group.event_count > 1:
        message = (
            GROUPED_MESSAGES if group.type == "message.received" else GROUPED_UPDATES
        )
        text = {
            locale: translate(message, locale, count=group.event_count)
            for locale in ("en", "ru")
        }
        params = {
            key: params[key]
            for key in ("object_id", "chat_id", "listing_id", "event_id", "booking_id")
            if str(params.get(key)) == str(group.object_id)
        }
    await save_notification(
        session,
        Notification(
            id=group.id,
            event_id=group.first_event_id,
            recipient_id=recipient,
            type=group.type,
            object_id=group.object_id,
            occurred_at=group.occurred_at,
            text=text,
            params=params,
            event_count=group.event_count,
            important=False,
        ),
    )
    await session.delete(group)


@source_consumers.register_handler("inbox")
async def persist_notifications(session: AsyncSession, job: JobInfo) -> None:
    event = NotificationEvent.model_validate(job.payload)
    if event.type not in _INBOX_EVENT_TYPES:
        raise ValueError(f"Unknown notification type: {event.type}")
    validator = validators.get(event.type)
    if validator is not None and not await validator(session, event):
        return
    if event.reminder_key is not None:
        reminder = await session.scalar(
            select(Reminder).where(Reminder.key == event.reminder_key).with_for_update()
        )
        if (
            reminder is None
            or not reminder.active
            or reminder.starts_at <= clock.now()
            or reminder.revision != event.reminder_revision
        ):
            return
    event_id = event.event_id or job.id
    important = event.important or event.type in IMPORTANT_TYPES
    now = clock.now()
    object_value = next(
        (
            event.params[key]
            for key in ("chat_id", "object_id", "listing_id", "event_id", "booking_id")
            if event.params.get(key)
        ),
        None,
    )
    object_id = UUID(str(object_value)) if object_value else None
    # All transactions acquire recipient locks in the same order.
    for recipient in sorted(event.recipients):
        await session.execute(
            insert(Inbox)
            .values(user_id=recipient, sequence=0, read_sequence=0)
            .on_conflict_do_nothing()
        )
        await session.get(Inbox, recipient, with_for_update=True)
        # A grouped event remains deduplicated even after its group is released.
        duplicate = await session.scalar(
            select(
                exists().where(
                    Notification.event_id == event_id,
                    Notification.recipient_id == recipient,
                )
                | exists().where(
                    GroupedEvent.event_id == event_id,
                    GroupedEvent.recipient_id == recipient,
                )
            )
        )
        if duplicate:
            continue
        notification = Notification(
            id=uuid5(event_id, str(recipient)),
            event_id=event_id,
            recipient_id=recipient,
            type=event.type,
            object_id=object_id,
            occurred_at=event.occurred_at or now,
            text=event.text,
            params=event.params,
            important=important,
        )
        if object_id is not None and not important:
            await group_event(session, notification, object_id, now)
        else:
            await save_notification(session, notification)


type ChannelAdapter = Callable[[AsyncSession, Notification, UUID], Awaitable[None]]


def register_channel(
    name: str,
    *,
    cross_border: bool = False,
    in_app: bool = False,
    browser: bool = False,
) -> Callable[[ChannelAdapter], ChannelAdapter]:
    """Register a delivery adapter, retried independently per channel.

    The last argument is the stable external idempotency key. Every adapter
    is external and honors the user's disabled types, muted chats and quiet
    hours, except in_app=True ones: the in-app realtime wakeup only points to
    the saved feed row. Adapters that must not run at all without consent
    register with cross_border=True; an adapter that sends a reduced,
    non-personal payload without consent (FCM) rechecks the live decision
    itself. External providers stay disabled until configured.
    """
    register = notification_consumers.register_handler(name)

    def decorator(adapter: ChannelAdapter) -> ChannelAdapter:
        async def deliver(session: AsyncSession, job: JobInfo) -> None:
            notification = await session.get(
                Notification, UUID(job.payload["notification_id"])
            )
            if notification is None:
                return
            if not in_app and (
                notification.type in IN_APP_ONLY_TYPES
                or not await external_delivery_allowed(
                    session, notification, browser=browser
                )
            ):
                return
            if cross_border:
                from campus.modules.identity import (  # noqa: PLC0415
                    cross_border_allowed,
                    lock_consent_state,
                )

                await lock_consent_state(session, notification.recipient_id)
                if not await cross_border_allowed(session, notification.recipient_id):
                    return
            await adapter(session, notification, job.id)

        register(deliver)
        return adapter

    return decorator


@register_channel("realtime", in_app=True)
async def publish_realtime(
    _session: AsyncSession, notification: Notification, delivery_id: UUID
) -> None:
    # Late import avoids cycles with modules that produce notifications.
    from campus.modules.realtime import publish_personal  # noqa: PLC0415

    await publish_personal(
        notification.recipient_id,
        {
            "notification_id": str(notification.id),
            "sequence": notification.sequence,
        },
        delivery_id,
    )


@register_channel("desktop")
async def publish_desktop_notification(
    session: AsyncSession, notification: Notification, delivery_id: UUID
) -> None:
    """Tell running desktops to resolve an eligible message in their inbox."""
    if notification.type != "message.received":
        return
    has_desktop = await session.scalar(
        select(
            exists().where(
                Session.user_id == notification.recipient_id,
                Session.platform == "desktop",
                Session.revoked_at.is_(None),
            )
        )
    )
    if not has_desktop or not await push_chat_allowed(
        session, notification, get_settings()
    ):
        return

    from campus.modules.realtime import publish_personal  # noqa: PLC0415 - import cycle

    await publish_personal(
        notification.recipient_id,
        {
            "desktop_notification": {
                "id": str(notification.id),
                "sequence": notification.sequence,
            }
        },
        delivery_id,
    )


async def replay_notification_events(session: AsyncSession) -> int:
    """Replay retained events after registering all channel adapters."""
    return await source_consumers.replay(session) + await notification_consumers.replay(
        session
    )
