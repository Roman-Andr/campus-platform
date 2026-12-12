"""Encrypted RFC 8291 Web Push delivery for live browser sessions."""

import json
from base64 import urlsafe_b64encode
from hashlib import sha256
from http import HTTPStatus
from uuid import UUID

import httpx2
import structlog
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
from httpx2 import AsyncClient
from pydantic import SecretStr
from pywebpush import (  # type: ignore[import-untyped]
    Vapid,
    WebPusher,
    WebPushException,
)
from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Settings, get_settings
from campus.core.jobs import JobInfo
from campus.core.outbox import add_message, outbox_handlers
from campus.modules.identity import (
    Session,
    SessionsRevoked,
    cross_border_allowed,
    lock_consent_state,
    session_consumers,
)
from campus.modules.notifications.delivery import register_channel
from campus.modules.notifications.models import Notification, WebPushSubscription
from campus.modules.notifications.preferences import (
    external_delivery_allowed,
    push_chat_allowed,
)

logger = structlog.get_logger(__name__)
# RFC 8030 guarantees at least 4096 bytes. Leave room for encryption overhead.
MAX_PAYLOAD_BYTES = 3800
SEND_SUBSCRIPTION = "notifications.send_web_push_subscription"


def push_endpoint(endpoint: str, settings: Settings) -> httpx2.URL | None:
    """Constrain the worker's outbound requests to configured push services."""
    try:
        url = httpx2.URL(endpoint)
    except httpx2.InvalidURL:
        return None
    if (
        url.scheme != "https"
        or url.port is not None
        or url.userinfo
        or url.fragment
        or not endpoint.isascii()
        or not any(
            url.host.endswith(host[1:]) if host.startswith("*.") else url.host == host
            for host in settings.web_push_allowed_hosts
        )
    ):
        return None
    return url


def _vapid_credentials(settings: Settings) -> tuple[SecretStr, str] | None:
    key, subject = settings.web_push_vapid_private_key, settings.web_push_vapid_subject
    return (key, subject) if key is not None and subject else None


def vapid_public_key(settings: Settings) -> str | None:
    credentials = _vapid_credentials(settings)
    if credentials is None:
        return None
    key, _ = credentials
    vapid = Vapid.from_raw(key.get_secret_value().encode("ascii"))
    raw = vapid.public_key.public_bytes(Encoding.X962, PublicFormat.UncompressedPoint)
    return urlsafe_b64encode(raw).decode().rstrip("=")


def payload_for(
    subscription: WebPushSubscription, notification: Notification, *, allowed: bool
) -> bytes:
    payload = {
        "id": str(notification.id),
        "sequence": notification.sequence,
        "binding": sha256(subscription.endpoint.encode()).hexdigest(),
    }
    if allowed:
        localized = json.dumps(
            {**payload, "text": notification.text}, ensure_ascii=False
        )
        if len(encoded := localized.encode()) <= MAX_PAYLOAD_BYTES:
            return encoded
    return json.dumps(payload).encode()


async def send_web_push(
    client: AsyncClient,
    settings: Settings,
    subscription: WebPushSubscription,
    payload: bytes,
) -> int | None:
    """Sign and encrypt the request, using a transport that rejects redirects."""
    endpoint = push_endpoint(subscription.endpoint, settings)
    credentials = _vapid_credentials(settings)
    if endpoint is None or credentials is None:
        return None
    private_key, subject = credentials
    pusher = WebPusher(
        {
            "endpoint": subscription.endpoint,
            "keys": {"p256dh": subscription.p256dh, "auth": subscription.auth},
        }
    )
    vapid = Vapid.from_raw(private_key.get_secret_value().encode("ascii"))
    headers = vapid.sign(
        {
            "aud": f"https://{endpoint.host}",
            "sub": subject,
        }
    )
    response = await client.post(
        endpoint,
        content=pusher.encode(payload)["body"],
        headers={
            **headers,
            "Content-Encoding": "aes128gcm",
            "Content-Type": "application/octet-stream",
            "TTL": str(settings.web_push_ttl_seconds),
        },
    )
    return response.status_code


async def _deliver_subscription(
    session: AsyncSession,
    client: httpx2.AsyncClient,
    settings: Settings,
    subscription: WebPushSubscription,
    payload: bytes,
) -> bool:
    """Return whether this attempt can be retried, without logging provider data."""
    try:
        status = await send_web_push(client, settings, subscription, payload)
    except httpx2.HTTPError:
        return True
    except ValueError, WebPushException:
        logger.warning("web_push_invalid_payload", subscription_id=str(subscription.id))
        return False
    if status in {HTTPStatus.NOT_FOUND, HTTPStatus.GONE}:
        await session.delete(subscription)
        return False
    if status in {HTTPStatus.REQUEST_TIMEOUT, HTTPStatus.TOO_MANY_REQUESTS} or (
        status is not None and status >= HTTPStatus.INTERNAL_SERVER_ERROR
    ):
        return True
    if status is None or not HTTPStatus.OK <= status < HTTPStatus.MULTIPLE_CHOICES:
        logger.warning(
            "web_push_rejected", status=status, subscription_id=str(subscription.id)
        )
    return False


@register_channel("web_push", browser=True)
async def queue_web_push(
    session: AsyncSession, notification: Notification, _delivery_id: UUID
) -> None:
    settings = get_settings()
    if _vapid_credentials(settings) is None:
        return
    ids = await session.scalars(
        select(WebPushSubscription.id).where(
            WebPushSubscription.user_id == notification.recipient_id
        )
    )
    for subscription_id in ids:
        # One retry budget per subscription. Failure of one provider cannot
        # roll back another provider's 404/410 cleanup or duplicate its send.
        add_message(
            session,
            SEND_SUBSCRIPTION,
            {
                "subscription_id": str(subscription_id),
                "notification_id": str(notification.id),
            },
        )


@outbox_handlers.register(SEND_SUBSCRIPTION)
async def deliver_web_push(session: AsyncSession, job: JobInfo) -> None:
    settings = get_settings()
    if _vapid_credentials(settings) is None:
        return
    notification = await session.get(Notification, UUID(job.payload["notification_id"]))
    if notification is None:
        return
    subscription = await session.scalar(
        select(WebPushSubscription)
        .join(Session, Session.id == WebPushSubscription.session_id)
        .where(
            WebPushSubscription.id == UUID(job.payload["subscription_id"]),
            WebPushSubscription.user_id == notification.recipient_id,
            Session.user_id == notification.recipient_id,
            Session.revoked_at.is_(None),
        )
        .with_for_update(of=(Session, WebPushSubscription))
    )
    if (
        subscription is None
        or not await external_delivery_allowed(
            session, notification, settings=settings, browser=True
        )
        or not await push_chat_allowed(session, notification, settings)
    ):
        return
    await lock_consent_state(session, notification.recipient_id)
    allowed = await cross_border_allowed(session, notification.recipient_id)
    payload = payload_for(subscription, notification, allowed=allowed)
    async with AsyncClient(
        timeout=settings.web_push_timeout, follow_redirects=False
    ) as client:
        retry = await _deliver_subscription(
            session, client, settings, subscription, payload
        )
    if retry:
        raise ConnectionError("Web Push service unavailable")


@session_consumers.register("web_push_subscriptions")
async def forget_revoked_subscriptions(
    session: AsyncSession, change: SessionsRevoked
) -> None:
    await session.execute(
        delete(WebPushSubscription).where(
            WebPushSubscription.session_id.in_(change.session_ids),
            WebPushSubscription.user_id == change.user_id,
        )
    )
