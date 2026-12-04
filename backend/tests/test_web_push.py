"""Browser push ownership, live consent and VAPID requests with PostgreSQL."""

import asyncio
from base64 import urlsafe_b64encode
from typing import Any
from uuid import UUID, uuid4

import http_ece  # type: ignore[import-untyped]
import httpx2
import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
from pydantic import SecretStr
from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncEngine

from campus.modules.identity import Session
from campus.modules.notifications import web_push
from campus.modules.notifications.models import WebPushSubscription
from tests.test_identity import Auth
from tests.test_listings import auth, borrower, owner, places
from tests.test_profile import Account
from tests.test_push import drain, enqueue, session_id, set_consent

__all__ = ["auth", "borrower", "owner", "places"]

ROOT = "/api/v1/notifications/web-push"
ENDPOINT = "https://fcm.googleapis.com/fcm/send/example"
BROWSER_KEY = ec.generate_private_key(ec.SECP256R1())
BROWSER_AUTH = b"0123456789abcdef"


def b64(raw: bytes) -> str:
    return urlsafe_b64encode(raw).decode().rstrip("=")


def subscription(endpoint: str) -> dict[str, str]:
    return {
        "endpoint": endpoint,
        "p256dh": b64(
            BROWSER_KEY.public_key().public_bytes(
                Encoding.X962, PublicFormat.UncompressedPoint
            )
        ),
        "auth": b64(BROWSER_AUTH),
    }


@pytest.fixture(autouse=True)
def web_push_config(auth: Auth, monkeypatch: pytest.MonkeyPatch) -> None:
    settings = auth.settings.model_copy(
        update={
            "notification_quiet_hours_enabled": False,
            "web_push_vapid_private_key": SecretStr(b64((1).to_bytes(32))),
            "web_push_vapid_subject": "mailto:push@example.org",
        }
    )
    monkeypatch.setattr(auth.app.state, "settings", settings)
    monkeypatch.setattr(web_push, "get_settings", lambda: settings)
    monkeypatch.setattr(
        "campus.modules.notifications.preferences.get_settings", lambda: settings
    )


async def use_browser(account: Account) -> UUID:
    auth = account.auth
    sid = await session_id(auth, account)
    await auth.db.execute(
        update(Session).where(Session.id == sid).values(platform="web")
    )
    await auth.db.commit()
    return sid


async def bind(
    account: Account, endpoint: str = ENDPOINT, key: UUID | None = None
) -> httpx2.Response:
    return await account.auth.client.put(
        f"{ROOT}/subscription",
        json=subscription(endpoint),
        headers={**account.headers, "Idempotency-Key": str(key or uuid4())},
    )


async def unbind(account: Account) -> httpx2.Response:
    return await account.auth.client.delete(
        f"{ROOT}/subscription",
        headers={**account.headers, "Idempotency-Key": str(uuid4())},
    )


async def subscriptions(auth: Auth) -> dict[UUID, str]:
    await auth.db.rollback()
    return dict(
        (
            await auth.db.execute(
                select(WebPushSubscription.session_id, WebPushSubscription.endpoint)
            )
        )
        .tuples()
        .all()
    )


async def test_registration_is_owner_scoped_and_idempotent(
    auth: Auth, owner: Account, borrower: Account
) -> None:
    denied = await bind(owner)
    assert denied.status_code == 403
    assert denied.headers["content-type"].startswith("application/problem+json")
    sid = await use_browser(owner)
    await use_browser(borrower)

    key = uuid4()
    responses = await asyncio.gather(bind(owner, key=key), bind(owner, key=key))
    assert [response.status_code for response in responses] == [204, 204]
    assert (await bind(owner, ENDPOINT + "rotated", key)).status_code == 409
    assert await subscriptions(auth) == {sid: ENDPOINT}

    assert (await unbind(borrower)).status_code == 204
    assert await subscriptions(auth) == {sid: ENDPOINT}
    assert (await bind(owner, ENDPOINT + "rotated")).status_code == 204
    assert await subscriptions(auth) == {sid: ENDPOINT + "rotated"}
    edge = "https://wns2-example.notify.windows.com/w/?token=example"
    assert (await bind(owner, edge)).status_code == 204
    assert await subscriptions(auth) == {sid: edge}
    assert (await unbind(owner)).status_code == 204
    assert await subscriptions(auth) == {}


@pytest.mark.parametrize(
    "endpoint",
    [
        "https://127.0.0.1/delivery",
        "https://fcm.googleapis.com.other.example/delivery",
        "https://fcm.googleapis.com@internal.example/delivery",
        "https://fcm.googleapis.com:8443/delivery",
        "http://fcm.googleapis.com/delivery",
    ],
)
async def test_registration_rejects_untrusted_push_destination(
    auth: Auth, owner: Account, endpoint: str
) -> None:
    await use_browser(owner)
    assert (await bind(owner, endpoint)).status_code == 422
    assert await subscriptions(auth) == {}


@pytest.mark.parametrize("expired", [404, 410])
async def test_vapid_delivery_uses_live_consent_and_prunes_expired(
    auth: Auth,
    owner: Account,
    engine: AsyncEngine,
    monkeypatch: pytest.MonkeyPatch,
    expired: int,
) -> None:
    await use_browser(owner)
    config = await auth.client.get(f"{ROOT}/config", headers=owner.headers)
    assert config.status_code == 200
    expected_public = config.json()["public_key"]
    assert (await bind(owner)).status_code == 204

    captured: list[tuple[httpx2.URL, dict[str, Any], bytes]] = []
    statuses = iter([201, 201, expired])

    async def post(
        _client: httpx2.AsyncClient,
        url: httpx2.URL,
        *,
        content: bytes,
        headers: dict[str, Any],
    ) -> httpx2.Response:
        captured.append((url, headers, content))
        return httpx2.Response(next(statuses))

    monkeypatch.setattr(httpx2.AsyncClient, "post", post)
    await enqueue(auth, owner, "Private name")
    await drain(engine, auth)
    await set_consent(auth, owner, accepted=True)
    await enqueue(auth, owner, "Private name")
    await drain(engine, auth)
    await set_consent(auth, owner, accepted=False)
    await enqueue(auth, owner, "Private name")
    await drain(engine, auth)

    assert len(captured) == 3
    for index, (url, headers, encrypted) in enumerate(captured):
        assert str(url) == ENDPOINT
        assert headers["Content-Encoding"] == "aes128gcm"
        assert headers["TTL"] == str(auth.settings.web_push_ttl_seconds)
        token, public = headers["Authorization"].removeprefix("vapid t=").split(",k=")
        assert public == expected_public
        claims = jwt.decode(
            token,
            ec.derive_private_key(1, ec.SECP256R1()).public_key(),
            algorithms=["ES256"],
            audience="https://fcm.googleapis.com",
            options={"verify_exp": False},
        )
        assert claims["sub"] == "mailto:push@example.org"
        decrypted = http_ece.decrypt(
            encrypted,
            private_key=BROWSER_KEY,
            auth_secret=BROWSER_AUTH,
            version="aes128gcm",
        )
        assert (b"Private name" in decrypted) == (index == 1)
    assert await subscriptions(auth) == {}


async def test_browser_type_preference_leaves_the_inbox_intact(
    auth: Auth, owner: Account, engine: AsyncEngine, monkeypatch: pytest.MonkeyPatch
) -> None:
    await use_browser(owner)
    assert (await bind(owner)).status_code == 204

    settings = await auth.client.patch(
        "/api/v1/notifications/settings",
        json={"version": 0, "browser_types": {"status.changed": False}},
        headers={**owner.headers, "Idempotency-Key": str(uuid4())},
    )
    assert settings.status_code == 200
    assert settings.json()["types"]["status.changed"] is True
    assert settings.json()["browser_types"]["status.changed"] is False

    async def unexpected(*_args: object) -> int:
        pytest.fail("A muted browser notification reached the push transport")

    monkeypatch.setattr(web_push, "send_web_push", unexpected)
    await enqueue(auth, owner)
    await drain(engine, auth)
    inbox = await auth.client.get("/api/v1/notifications", headers=owner.headers)
    assert [item["type"] for item in inbox.json()["items"]] == ["status.changed"]
