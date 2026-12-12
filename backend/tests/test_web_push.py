"""Browser push ownership, live consent and VAPID requests with PostgreSQL."""

import asyncio
import json
from base64 import urlsafe_b64encode
from collections import Counter
from collections.abc import Callable
from typing import Any
from uuid import UUID, uuid4

import http_ece  # type: ignore[import-untyped]
import httpx2
import jwt
import pytest
import time_machine
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
from pydantic import SecretStr
from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncEngine

from campus.core import clock
from campus.modules.identity import Session
from campus.modules.notifications import web_push
from campus.modules.notifications.models import WebPushSubscription
from tests.test_identity import EMAIL, Auth
from tests.test_listings import auth, borrower, owner, places
from tests.test_profile import Account
from tests.test_push import drain, enqueue, set_consent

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


type PushResponse = Callable[[httpx2.Request], httpx2.Response]


@pytest.fixture(autouse=True)
def push_transport(monkeypatch: pytest.MonkeyPatch) -> Callable[[PushResponse], None]:
    """Use only mock traffic for the worker, not the API test client."""

    def install(handler: PushResponse) -> None:
        def client(**kwargs: Any) -> httpx2.AsyncClient:
            assert kwargs["follow_redirects"] is False
            return httpx2.AsyncClient(transport=httpx2.MockTransport(handler), **kwargs)

        monkeypatch.setattr(web_push, "AsyncClient", client)

    def unexpected(_request: httpx2.Request) -> httpx2.Response:
        pytest.fail("Unmocked Web Push provider request")

    install(unexpected)
    return install


async def use_browser(account: Account) -> UUID:
    auth = account.auth
    claims = jwt.decode(
        account.tokens["access_token"], options={"verify_signature": False}
    )
    sid = UUID(claims["sid"])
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
    rows = await auth.db.scalars(select(WebPushSubscription))
    return {row.session_id: row.endpoint for row in rows}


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
    reused = await bind(owner, ENDPOINT + "rotated", key)
    assert reused.status_code == 422
    assert reused.json()["code"] == "idempotency_key_reused"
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
    push_transport: Callable[[PushResponse], None],
    expired: int,
) -> None:
    await use_browser(owner)
    config = await auth.client.get(f"{ROOT}/config", headers=owner.headers)
    assert config.status_code == 200
    expected_public = config.json()["public_key"]
    assert (await bind(owner)).status_code == 204

    captured: list[httpx2.Request] = []
    statuses = iter([201, 201, 201, expired])

    def post(request: httpx2.Request) -> httpx2.Response:
        captured.append(request)
        return httpx2.Response(next(statuses))

    push_transport(post)
    short = "Private name"
    oversized = short + "я" * (web_push.MAX_PAYLOAD_BYTES // 3)
    deliveries = [(False, short), (True, short), (True, oversized), (False, short)]
    current = False
    for allowed, text in deliveries:
        if allowed != current:
            await set_consent(auth, owner, accepted=allowed)
            current = allowed
        await enqueue(auth, owner, text)
        await drain(engine, auth)

    assert len(captured) == len(deliveries)
    for index, request in enumerate(captured):
        assert str(request.url) == ENDPOINT
        headers = request.headers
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
            request.content,
            private_key=BROWSER_KEY,
            auth_secret=BROWSER_AUTH,
            version="aes128gcm",
        )
        decoded = json.loads(decrypted)
        assert len(decrypted) <= web_push.MAX_PAYLOAD_BYTES
        expected = {"id", "sequence", "binding"}
        if index == 1:
            expected.add("text")
            assert decoded["text"] == {"en": short, "ru": short}
        assert decoded.keys() == expected
    assert await subscriptions(auth) == {}


async def test_retry_does_not_resend_or_restore_an_expired_subscription(
    auth: Auth,
    owner: Account,
    engine: AsyncEngine,
    push_transport: Callable[[PushResponse], None],
) -> None:
    expired_endpoint = ENDPOINT + "-expired"
    flaky_endpoint = ENDPOINT + "-retry"
    await use_browser(owner)
    second = Account(auth, await auth.login(email=EMAIL, device_id=str(uuid4())))
    active_session = await use_browser(second)
    assert (await bind(owner, expired_endpoint)).status_code == 204
    assert (await bind(second, flaky_endpoint)).status_code == 204
    attempts: Counter[str] = Counter()

    def send(request: httpx2.Request) -> httpx2.Response:
        endpoint = str(request.url)
        attempts[endpoint] += 1
        if endpoint == expired_endpoint:
            return httpx2.Response(410)
        assert endpoint == flaky_endpoint
        return httpx2.Response(429 if attempts[flaky_endpoint] == 1 else 201)

    push_transport(send)
    with time_machine.travel(clock.now(), tick=False) as timer:
        await enqueue(auth, owner)
        await drain(engine, auth)
        assert attempts == {expired_endpoint: 1, flaky_endpoint: 1}
        assert await subscriptions(auth) == {active_session: flaky_endpoint}

        timer.shift(auth.settings.job_retry_base_delay)
        await drain(engine, auth)
        timer.shift(auth.settings.job_retry_max_delay)
        await drain(engine, auth)

    assert attempts == {expired_endpoint: 1, flaky_endpoint: 2}
    assert await subscriptions(auth) == {active_session: flaky_endpoint}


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
