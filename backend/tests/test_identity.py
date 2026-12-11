"""Authentication acceptance and concurrency tests on PostgreSQL and Redis."""

import asyncio
import re
from collections.abc import AsyncIterator
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from typing import Any
from uuid import UUID, uuid4

import httpx2
import jwt
import pytest
import time_machine
from fastapi import FastAPI, Request
from pydantic import SecretStr, ValidationError
from redis.asyncio import Redis
from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from campus.api.app import create_app
from campus.core import clock
from campus.core.config import Settings
from campus.core.db import create_engine, create_session_factory
from campus.core.i18n import translate
from campus.core.idempotency import IdempotencyKey, store_response
from campus.core.logging import configure_logging
from campus.core.mail import MAIL_TOPIC, queue_email
from campus.core.outbox import OutboxMessage, add_message
from campus.core.web import api_router
from campus.core.web.auth import CurrentUser, digest
from campus.modules.identity import (
    RefreshToken,
    Session,
    SignInCode,
    User,
    delete_expired_credentials,
    seed_documents,
)
from campus.modules.identity.api import MAIL_SUBJECT, EmailInput
from campus.modules.university import AccountType, EmailDomain
from tests.services import CENTRIFUGO_TOKEN_SECRET, CentrifugoConfig
from tests.web_app import CLIENT_HEADERS, serve

EMAIL = "student@university.example"
DEVICE = str(uuid4())
SECRET = "testing-sign-in-secret-at-least-32-characters"  # noqa: S105 - test key
CENTRIFUGO_SECRET = CENTRIFUGO_TOKEN_SECRET


@dataclass
class Auth:
    client: httpx2.AsyncClient
    db: AsyncSession
    settings: Settings
    redis: Redis
    app: FastAPI

    def peer(self, host: str) -> httpx2.AsyncClient:
        """A client of the running app connecting from ``host``."""
        transport = httpx2.ASGITransport(app=self.app, client=(host, 40000))
        return httpx2.AsyncClient(
            transport=transport, base_url="http://test", headers=CLIENT_HEADERS
        )

    async def post(
        self, path: str, data: dict[str, Any] | None = None, **headers: str
    ) -> httpx2.Response:
        return await self.client.post(
            "/api/v1/auth" + path,
            json=data,
            headers={"Idempotency-Key": str(uuid4()), **headers},
        )

    async def code(self, email: str = EMAIL) -> str:
        response = await self.post("/sign-in-codes", {"email": email})
        assert response.status_code == 202, response.text
        self.db.expire_all()
        message = await self.db.scalar(
            select(OutboxMessage)
            .where(
                OutboxMessage.topic == MAIL_TOPIC,
                OutboxMessage.payload["to"].as_string()
                == EmailInput(email=email).email,
                OutboxMessage.payload["subject"].as_string()
                == translate(MAIL_SUBJECT, self.settings.default_locale),
            )
            .order_by(OutboxMessage.id.desc())
            .limit(1)
        )
        assert message is not None
        match = re.search(r"\b[0-9]{6}\b", message.payload["text"])
        assert match is not None
        await self.db.rollback()
        return match[0]

    async def documents(self) -> list[str]:
        documents = (await self.client.get("/api/v1/documents")).json()
        return [d["id"] for d in documents if d["required"]]

    async def login(self, **overrides: Any) -> dict[str, Any]:
        accepted = await self.documents()
        code = await self.code(overrides.get("email", EMAIL))
        response = await self.post(
            "/sign-in",
            {
                "email": EMAIL,
                "code": code,
                "device_id": DEVICE,
                "accepted_document_ids": accepted,
                "first_name": "Иван",
                "last_name": "O'Neil",
                **overrides,
            },
        )
        assert response.status_code == 200, response.text
        result: dict[str, Any] = response.json()
        return result


@pytest.fixture
async def auth(
    database_url: str, redis_url: str, centrifugo_config: CentrifugoConfig
) -> AsyncIterator[Auth]:
    settings = Settings(
        database_url=SecretStr(database_url),
        redis_url=SecretStr(redis_url),
        auth_secret_key=SecretStr(SECRET),
        centrifugo_token_hmac_secret=SecretStr(centrifugo_config.token_secret),
        centrifugo_api_url=centrifugo_config.api_url,
        centrifugo_api_key=SecretStr(centrifugo_config.api_key),
    )
    engine = create_engine(settings)
    async with (
        create_session_factory(engine)() as db,
        Redis.from_url(redis_url) as redis,
    ):
        await redis.flushdb()
        db.add_all(
            [
                EmailDomain(
                    domain="university.example", account_type=AccountType.STUDENT
                ),
                EmailDomain(domain="staff.example", account_type=AccountType.EMPLOYEE),
            ]
        )
        await seed_documents(db)
        await db.commit()
        app = create_app(settings)
        router = api_router()

        @router.get("/api/v1/private")
        async def private(principal: CurrentUser, request: Request) -> dict[str, str]:
            assert request.state.principal == principal
            return {"user_id": str(principal.user_id)}

        app.include_router(router)
        async with serve(app) as client:
            yield Auth(client, db, settings, redis, app)
    await engine.dispose()


@pytest.mark.parametrize(
    ("email", "account_type"),
    [(EMAIL.upper(), "student"), ("teacher@staff.example", "employee")],
)
async def test_registration_and_token_hashes(
    auth: Auth, email: str, account_type: str
) -> None:
    tokens = await auth.login(email=email)
    assert tokens["user"]["email"] == email.lower()
    assert tokens["user"]["account_type"] == account_type
    assert tokens["expires_in"] == 900
    payload = jwt.decode(tokens["access_token"], SECRET, algorithms=["HS256"])
    assert payload["sub"] == tokens["user"]["id"]
    assert payload["sid"]
    challenge = await auth.db.scalar(select(SignInCode))
    assert challenge is not None
    assert challenge.consumed_at
    token = await auth.db.scalar(select(RefreshToken))
    assert token is not None
    assert token.token_hash != tokens["refresh_token"]
    assert (
        timedelta(days=30) - timedelta(seconds=1)
        < (token.expires_at - token.created_at)
        <= timedelta(days=30)
    )
    device = await auth.db.get(Session, UUID(payload["sid"]))
    assert device is not None
    assert device.platform == "android"


@pytest.mark.parametrize(
    "email",
    [
        "a@external.example",
        "a@sub.university.example",
        "a@university.example.evil.example",
    ],
)
async def test_domain_exact_match(auth: Auth, email: str) -> None:
    response = await auth.post("/sign-in-codes", {"email": email})
    assert response.status_code == 202
    assert response.json() is None
    response = await auth.post(
        "/sign-in", {"email": email, "code": "123456", "device_id": DEVICE}
    )
    assert response.status_code == 401
    assert await auth.db.scalar(select(User)) is None
    assert await auth.db.scalar(select(OutboxMessage)) is None


async def test_code_ignores_newer_outbox_messages(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    post = auth.post

    async def post_with_newer_messages(
        path: str, data: dict[str, Any]
    ) -> httpx2.Response:
        response = await post(path, data)
        queue_email(auth.db, to=EMAIL, subject="Account notice", text="Account notice")
        queue_email(
            auth.db,
            to="other@university.example",
            subject=translate(MAIL_SUBJECT, auth.settings.default_locale),
            text="Another recipient's code",
        )
        add_message(auth.db, "test.unrelated", {})
        await auth.db.commit()
        return response

    monkeypatch.setattr(auth, "post", post_with_newer_messages)
    code = await auth.code()
    challenge = await auth.db.scalar(select(SignInCode))
    assert challenge is not None
    assert challenge.code_hash == digest(auth.settings, EMAIL + ":" + code)


async def test_registration_required_does_not_consume_code(auth: Auth) -> None:
    code = await auth.code()
    data = {"email": EMAIL, "code": code, "device_id": DEVICE}
    response = await auth.post("/sign-in", data)
    assert response.json()["code"] == "registration_required"
    response = await auth.post(
        "/sign-in",
        {
            **data,
            "first_name": "Anna-Maria",
            "last_name": "Smith",
            "accepted_document_ids": await auth.documents(),
        },
    )
    assert response.status_code == 200
    assert (await auth.post("/sign-in", data)).json()["code"] == "sign_in_code_expired"


@pytest.mark.parametrize("name", ["123", "a@example.com", "   ", "<script>", "--"])
async def test_names_are_real_name_characters(auth: Auth, name: str) -> None:
    response = await auth.post(
        "/sign-in",
        {"email": EMAIL, "code": "123456", "device_id": DEVICE, "first_name": name},
    )
    assert response.status_code == 422
    assert response.json()["code"] == "validation_failed"
    assert response.json()["errors"][0]["detail"] == "Неверный формат."


async def test_unknown_and_expired_code(auth: Auth) -> None:
    data = {"email": EMAIL, "code": "123456", "device_id": DEVICE}
    assert (await auth.post("/sign-in", data)).json()["code"] == "sign_in_code_expired"
    with time_machine.travel(clock.now(), tick=False) as travel:
        code = await auth.code()
        travel.shift(timedelta(minutes=10))
        response = await auth.post("/sign-in", {**data, "code": code})
        assert response.json()["code"] == "sign_in_code_expired"


async def test_parallel_attempts_are_bounded_and_resend_resets(auth: Auth) -> None:
    code = await auth.code()
    wrong = "000000" if code != "000000" else "111111"
    responses = await asyncio.gather(
        *(
            auth.post("/sign-in", {"email": EMAIL, "code": wrong, "device_id": DEVICE})
            for _ in range(10)
        )
    )
    codes = [r.json()["code"] for r in responses]
    assert codes.count("sign_in_code_invalid") == 5
    assert codes.count("sign_in_code_attempts_exceeded") == 5
    challenge = await auth.db.scalar(select(SignInCode))
    assert challenge is not None
    assert challenge.attempts == 5
    await auth.db.rollback()
    assert (
        await auth.post("/sign-in", {"email": EMAIL, "code": code, "device_id": DEVICE})
    ).json()["code"] == "sign_in_code_attempts_exceeded"
    assert (await auth.login())["user"]["email"] == EMAIL


async def test_parallel_code_consumption(auth: Auth) -> None:
    code = await auth.code()
    data = {
        "email": EMAIL,
        "code": code,
        "device_id": DEVICE,
        "accepted_document_ids": await auth.documents(),
        "first_name": "John",
        "last_name": "Smith",
    }
    responses = await asyncio.gather(*(auth.post("/sign-in", data) for _ in range(2)))
    assert sorted(r.status_code for r in responses) == [200, 401]
    assert len((await auth.db.scalars(select(User))).all()) == 1
    assert len((await auth.db.scalars(select(Session))).all()) == 1


async def test_resend_invalidates_previous_code(auth: Auth) -> None:
    old = await auth.code()
    new = await auth.code()
    challenge = await auth.db.scalar(select(SignInCode))
    assert challenge is not None
    assert challenge.code_hash == digest(auth.settings, EMAIL + ":" + new)
    assert challenge.code_hash != new
    if old != new:
        response = await auth.post(
            "/sign-in", {"email": EMAIL, "code": old, "device_id": DEVICE}
        )
        assert response.json()["code"] == "sign_in_code_invalid"


async def test_refresh_rotation_and_reuse_revokes_entire_chain(auth: Auth) -> None:
    first = await auth.login()
    second_response = await auth.post(
        "/token/refresh", {"refresh_token": first["refresh_token"], "device_id": DEVICE}
    )
    assert second_response.status_code == 200
    second = second_response.json()
    assert second["refresh_token"] != first["refresh_token"]
    third = (
        await auth.post(
            "/token/refresh",
            {"refresh_token": second["refresh_token"], "device_id": DEVICE},
        )
    ).json()
    assert "access_token" in third
    replay = await auth.post(
        "/token/refresh", {"refresh_token": first["refresh_token"], "device_id": DEVICE}
    )
    assert replay.status_code == 401
    for tokens in (first, second, third):
        response = await auth.client.get(
            "/api/v1/private",
            headers={"Authorization": "Bearer " + tokens["access_token"]},
        )
        assert response.status_code == 401
        response = await auth.post(
            "/token/refresh",
            {"refresh_token": tokens["refresh_token"], "device_id": DEVICE},
        )
        assert response.status_code == 401
    device = await auth.db.scalar(select(Session))
    assert device is not None
    assert device.revoked_at
    assert await auth.redis.exists(f"auth:revoked:{device.id}")


async def test_parallel_refresh_revokes_winning_descendant(auth: Auth) -> None:
    tokens = await auth.login()
    data = {"refresh_token": tokens["refresh_token"], "device_id": DEVICE}
    responses = await asyncio.gather(
        auth.post("/token/refresh", data), auth.post("/token/refresh", data)
    )
    assert sorted(r.status_code for r in responses) == [200, 401]
    winner = next(r.json() for r in responses if r.status_code == 200)
    assert (
        await auth.post(
            "/token/refresh", {**data, "refresh_token": winner["refresh_token"]}
        )
    ).status_code == 401


async def test_wrong_device_revokes_session(auth: Auth) -> None:
    tokens = await auth.login()
    response = await auth.post(
        "/token/refresh",
        {"refresh_token": tokens["refresh_token"], "device_id": str(uuid4())},
    )
    assert response.status_code == 401
    assert (
        await auth.client.get(
            "/api/v1/private",
            headers={"Authorization": "Bearer " + tokens["access_token"]},
        )
    ).status_code == 401


async def test_refresh_expiration(auth: Auth) -> None:
    with time_machine.travel(clock.now(), tick=False) as travel:
        tokens = await auth.login()
        travel.shift(timedelta(days=30))
        response = await auth.post(
            "/token/refresh",
            {"refresh_token": tokens["refresh_token"], "device_id": DEVICE},
        )
        assert response.status_code == 401
    assert (
        await auth.post(
            "/token/refresh", {"refresh_token": "unknown", "device_id": DEVICE}
        )
    ).status_code == 401


async def test_same_device_sign_in_revokes_previous_session(auth: Auth) -> None:
    first = await auth.login()
    second = await auth.login(first_name=None, last_name=None)
    assert second["user"] == first["user"]
    assert (
        await auth.client.get(
            "/api/v1/private",
            headers={"Authorization": "Bearer " + first["access_token"]},
        )
    ).status_code == 401
    assert (
        await auth.client.get(
            "/api/v1/private",
            headers={"Authorization": "Bearer " + second["access_token"]},
        )
    ).status_code == 200
    assert (
        await auth.post(
            "/token/refresh",
            {"refresh_token": first["refresh_token"], "device_id": DEVICE},
        )
    ).status_code == 401


async def test_access_matrix_and_logout(auth: Auth) -> None:
    assert (await auth.client.get("/api/v1/private")).status_code == 401
    assert (await auth.post("/sign-out")).status_code == 401
    tokens = await auth.login()
    headers = {"Authorization": "Bearer " + tokens["access_token"]}
    response = await auth.client.get("/api/v1/private", headers=headers)
    assert response.json() == {"user_id": tokens["user"]["id"]}
    assert (await auth.post("/sign-out", **headers)).status_code == 204
    assert (await auth.post("/sign-out", **headers)).status_code == 401
    assert (
        await auth.client.get("/api/v1/private", headers=headers)
    ).status_code == 401
    assert (
        await auth.post(
            "/token/refresh",
            {"refresh_token": tokens["refresh_token"], "device_id": DEVICE},
        )
    ).status_code == 401


@pytest.mark.parametrize(
    "authorization",
    [
        "Basic secret",
        "Bearer invalid",
        "Bearer",
        "Bearer "
        + jwt.encode(
            {"sub": str(uuid4()), "sid": str(uuid4()), "exp": 9999999999},
            "wrong-signing-key-at-least-32-characters",
            algorithm="HS256",
        ),
    ],
)
async def test_invalid_access_token(auth: Auth, authorization: str) -> None:
    response = await auth.client.get(
        "/api/v1/private", headers={"Authorization": authorization}
    )
    assert response.status_code == 401
    assert response.headers["WWW-Authenticate"] == "Bearer"


async def test_access_expiration(auth: Auth) -> None:
    with time_machine.travel(clock.now(), tick=False) as travel:
        tokens = await auth.login()
        travel.shift(timedelta(minutes=15))
        response = await auth.client.get(
            "/api/v1/private",
            headers={"Authorization": "Bearer " + tokens["access_token"]},
        )
        assert response.status_code == 401


async def test_email_rate_limits_and_private_redis_keys(auth: Auth) -> None:
    for _ in range(3):
        assert (await auth.post("/sign-in-codes", {"email": EMAIL})).status_code == 202
    response = await auth.post("/sign-in-codes", {"email": EMAIL.upper()})
    assert response.status_code == 429
    assert 1 <= int(response.headers["Retry-After"]) <= 900
    assert response.json()["code"] == "rate_limited"
    keys = await auth.redis.keys("*")
    assert keys
    assert all(EMAIL.encode() not in key and b"127.0.0.1" not in key for key in keys)


async def test_ip_rate_limit_on_requests_and_attempts(auth: Auth) -> None:
    # Different addresses cannot bypass the shared IP budget.
    for index in range(60):
        path = "/sign-in-codes" if index % 2 else "/sign-in"
        data = {"email": f"user{index}@university.example"}
        if path == "/sign-in":
            data.update(code="123456", device_id=DEVICE)
        assert (await auth.post(path, data)).status_code in (202, 401)
    response = await auth.post("/sign-in-codes", {"email": EMAIL})
    assert response.status_code == 429
    assert 1 <= int(response.headers["Retry-After"]) <= 60


async def request_code(
    client: httpx2.AsyncClient, index: int, forwarded_for: str | None = None
) -> int:
    headers = {"Idempotency-Key": str(uuid4())}
    if forwarded_for is not None:
        headers["X-Forwarded-For"] = forwarded_for
    response = await client.post(
        "/api/v1/auth/sign-in-codes",
        json={"email": f"user{index}@university.example"},
        headers=headers,
    )
    return response.status_code


async def test_clients_behind_trusted_proxy_have_separate_ip_limits(
    auth: Auth,
) -> None:
    # The proxy (127.0.0.1 is trusted by default) forwards two clients.
    async with auth.peer("127.0.0.1") as proxy:
        for index in range(60):
            assert await request_code(proxy, index, "198.51.100.1") == 202
        assert await request_code(proxy, 60, "198.51.100.1") == 429
        # A proxy appends the peer it got the request from to the chain.
        assert await request_code(proxy, 61, "10.1.1.1, 198.51.100.1") == 429
        assert await request_code(proxy, 62, "198.51.100.2") == 202
        assert await request_code(proxy, 63) == 202


async def test_forwarded_for_from_untrusted_peer_is_ignored(auth: Auth) -> None:
    async with auth.peer("203.0.113.7") as client:
        for index in range(60):
            assert await request_code(client, index, f"198.51.100.{index}") == 202
        assert await request_code(client, 60, "198.51.100.200") == 429
    async with auth.peer("203.0.113.8") as other:
        assert await request_code(other, 61) == 202


async def test_idempotent_sign_in(auth: Auth) -> None:
    code = await auth.code()
    data = {
        "email": EMAIL,
        "code": code,
        "device_id": DEVICE,
        "accepted_document_ids": await auth.documents(),
        "first_name": "John",
        "last_name": "Smith",
    }
    key = str(uuid4())
    first = await auth.post("/sign-in", data, **{"Idempotency-Key": key})
    second = await auth.post("/sign-in", data, **{"Idempotency-Key": key})
    assert first.status_code == 200
    assert second.json() == first.json()
    assert second.headers["Idempotent-Replayed"] == "true"


async def test_no_sensitive_data_in_logs(
    auth: Auth, capsys: pytest.CaptureFixture[str]
) -> None:
    configure_logging(auth.settings, process="api")
    code = await auth.code()
    response = await auth.post(
        "/sign-in",
        {
            "email": EMAIL,
            "code": code,
            "device_id": DEVICE,
            "accepted_document_ids": await auth.documents(),
            "first_name": "John",
            "last_name": "Smith",
        },
    )
    tokens = response.json()
    assert response.status_code == 200
    await auth.post(
        "/token/refresh",
        {"refresh_token": tokens["refresh_token"], "device_id": DEVICE},
    )
    await auth.post("/sign-out", Authorization="Bearer " + tokens["access_token"])
    logs = capsys.readouterr().out
    assert logs
    for sensitive in (
        EMAIL,
        code,
        tokens["access_token"],
        tokens["refresh_token"],
        "John",
        "Smith",
    ):
        assert sensitive not in logs


async def test_mail_localization_and_non_disclosure(auth: Auth) -> None:
    responses = []
    for locale in ("ru", "en"):
        response = await auth.post(
            "/sign-in-codes", {"email": EMAIL}, **{"Accept-Language": locale}
        )
        responses.append(response.json())
        message = await auth.db.scalar(
            select(OutboxMessage).order_by(OutboxMessage.id.desc()).limit(1)
        )
        assert message is not None
        assert ("Your" if locale == "en" else "Ваш") in message.payload["subject"]
        minutes = int(auth.settings.sign_in_code_ttl.total_seconds() // 60)
        assert f" {minutes} " in message.payload["text"]
        assert f"{minutes}.0" not in message.payload["text"]
        await auth.db.rollback()
    assert responses[0] == responses[1]


def test_openapi_authentication() -> None:
    schema = create_app(Settings()).openapi()
    assert schema["paths"]["/api/v1/auth/sign-out"]["post"]["security"] == [
        {"HTTPBearer": []}
    ]
    assert "429" in schema["paths"]["/api/v1/auth/sign-in"]["post"]["responses"]
    assert schema["components"]["securitySchemes"]["HTTPBearer"]["scheme"] == "bearer"


@pytest.mark.parametrize(
    "overrides",
    [
        {"sign_in_email_limits": "nonsense"},
        {"sign_in_ip_limits": ""},
        {"auth_secret_key": SecretStr("short")},
        {"sign_in_code_max_attempts": 0},
        {"access_token_ttl": timedelta(0)},
    ],
)
def test_invalid_auth_settings(overrides: dict[str, Any]) -> None:
    with pytest.raises(ValidationError):
        Settings(**overrides)


async def test_refresh_is_idempotent(auth: Auth) -> None:
    tokens = await auth.login()
    data = {"refresh_token": tokens["refresh_token"], "device_id": DEVICE}
    headers = {"Idempotency-Key": str(uuid4())}
    first = await auth.post("/token/refresh", data, **headers)
    second = await auth.post("/token/refresh", data, **headers)
    assert first.status_code == 200
    assert second.json() == first.json()
    assert second.headers["Idempotent-Replayed"] == "true"
    assert (
        await auth.client.get(
            "/api/v1/private",
            headers={"Authorization": "Bearer " + first.json()["access_token"]},
        )
    ).status_code == 200


async def stored_responses(auth: Auth) -> list[bytes]:
    auth.db.expire_all()
    rows = (await auth.db.scalars(select(IdempotencyKey.response))).all()
    await auth.db.rollback()
    return [row for row in rows if row is not None]


async def test_stored_responses_hold_no_plaintext_tokens(auth: Auth) -> None:
    tokens = await auth.login()
    refreshed = await auth.post(
        "/token/refresh",
        {"refresh_token": tokens["refresh_token"], "device_id": DEVICE},
    )
    assert refreshed.status_code == 200

    stored = await stored_responses(auth)
    # Code request, sign-in and refresh.
    assert len(stored) == 3
    for response in stored:
        for secret in (
            tokens["access_token"],
            tokens["refresh_token"],
            refreshed.json()["access_token"],
            refreshed.json()["refresh_token"],
            "access_token",
            EMAIL,
        ):
            assert secret.encode() not in response


async def test_lost_sign_in_response_is_recovered(auth: Auth) -> None:
    code = await auth.code()
    data = {
        "email": EMAIL,
        "code": code,
        "device_id": DEVICE,
        "accepted_document_ids": await auth.documents(),
        "first_name": "John",
        "last_name": "Smith",
    }
    key = {"Idempotency-Key": str(uuid4())}
    await auth.post("/sign-in", data, **key)  # The response is lost.

    recovered = await auth.post("/sign-in", data, **key)
    assert recovered.status_code == 200
    assert recovered.headers["Idempotent-Replayed"] == "true"
    tokens = recovered.json()
    private = await auth.client.get(
        "/api/v1/private", headers={"Authorization": "Bearer " + tokens["access_token"]}
    )
    assert private.status_code == 200
    refreshed = await auth.post(
        "/token/refresh",
        {"refresh_token": tokens["refresh_token"], "device_id": DEVICE},
    )
    assert refreshed.status_code == 200
    # One session: the repeat did not sign in again.
    assert len((await auth.db.scalars(select(Session))).all()) == 1


async def test_lost_refresh_response_is_recovered(auth: Auth) -> None:
    tokens = await auth.login()
    data = {"refresh_token": tokens["refresh_token"], "device_id": DEVICE}
    key = {"Idempotency-Key": str(uuid4())}
    await auth.post("/token/refresh", data, **key)  # The response is lost.

    recovered = await auth.post("/token/refresh", data, **key)
    assert recovered.status_code == 200
    assert recovered.headers["Idempotent-Replayed"] == "true"
    # The recovered refresh token continues the chain; the session lives.
    refreshed = await auth.post(
        "/token/refresh",
        {"refresh_token": recovered.json()["refresh_token"], "device_id": DEVICE},
    )
    assert refreshed.status_code == 200
    auth.db.expire_all()
    device = await auth.db.scalar(select(Session))
    assert device is not None
    assert device.revoked_at is None
    assert len((await auth.db.scalars(select(RefreshToken))).all()) == 3


async def test_lost_refresh_response_with_new_key_revokes_session(auth: Auth) -> None:
    """A repeat must reuse its key: a new key is a reuse of the old token."""
    tokens = await auth.login()
    data = {"refresh_token": tokens["refresh_token"], "device_id": DEVICE}
    await auth.post("/token/refresh", data)

    assert (await auth.post("/token/refresh", data)).status_code == 401
    auth.db.expire_all()
    device = await auth.db.scalar(select(Session))
    assert device is not None
    assert device.revoked_at is not None


@pytest.mark.parametrize("failure", ["store", "commit"])
async def test_failure_between_rotation_and_stored_response(
    auth: Auth, monkeypatch: pytest.MonkeyPatch, failure: str
) -> None:
    tokens = await auth.login()
    data = {"refresh_token": tokens["refresh_token"], "device_id": DEVICE}
    key = {"Idempotency-Key": str(uuid4())}
    failures = 1

    def fail_once() -> None:
        nonlocal failures
        if failures:
            failures -= 1
            raise RuntimeError("Simulated failure after the rotation")

    async def failing_store(*args: Any, **kwargs: Any) -> None:
        fail_once()
        await store_response(*args, **kwargs)

    commit = AsyncSession.commit

    async def failing_commit(self: AsyncSession) -> None:
        fail_once()
        await commit(self)

    if failure == "store":
        monkeypatch.setattr("campus.core.web.routing.store_response", failing_store)
    else:
        monkeypatch.setattr(AsyncSession, "commit", failing_commit)

    response = await auth.post("/token/refresh", data, **key)
    assert response.status_code == 500
    assert failures == 0
    # The rotation rolled back together with the key: the old token is
    # unused, the session lives, nothing is stored.
    auth.db.expire_all()
    rows = (await auth.db.scalars(select(RefreshToken))).all()
    assert len(rows) == 1
    assert rows[0].used_at is None
    device = await auth.db.scalar(select(Session))
    assert device is not None
    assert device.revoked_at is None
    assert len(await stored_responses(auth)) == 2

    # The repeat with the same key rotates once and stores the result.
    retried = await auth.post("/token/refresh", data, **key)
    assert retried.status_code == 200
    assert "Idempotent-Replayed" not in retried.headers
    replayed = await auth.post("/token/refresh", data, **key)
    assert replayed.json() == retried.json()
    auth.db.expire_all()
    assert len((await auth.db.scalars(select(RefreshToken))).all()) == 2


async def test_logout_preserves_other_device_and_user_scopes(auth: Auth) -> None:
    first = await auth.login()
    other_device = await auth.login(device_id=str(uuid4()))
    other_user = await auth.login(email="other@staff.example")
    key = str(uuid4())
    for tokens in (first, other_user):
        response = await auth.post(
            "/sign-out",
            **{
                "Authorization": "Bearer " + tokens["access_token"],
                "Idempotency-Key": key,
            },
        )
        assert response.status_code == 204
        assert "Idempotent-Replayed" not in response.headers
    response = await auth.client.get(
        "/api/v1/private",
        headers={"Authorization": "Bearer " + other_device["access_token"]},
    )
    assert response.status_code == 200


async def test_new_and_existing_email_responses_match(auth: Auth) -> None:
    first = await auth.post("/sign-in-codes", {"email": EMAIL})
    await auth.login()
    existing = await auth.post("/sign-in-codes", {"email": EMAIL})
    assert first.status_code == existing.status_code == 202
    assert first.json() == existing.json()


async def test_correct_code_on_last_attempt(auth: Auth) -> None:
    code = await auth.code()
    wrong = "000000" if code != "000000" else "111111"
    data = {"email": EMAIL, "code": wrong, "device_id": DEVICE}
    for _ in range(4):
        assert (await auth.post("/sign-in", data)).json()[
            "code"
        ] == "sign_in_code_invalid"
    response = await auth.post(
        "/sign-in",
        {
            **data,
            "code": code,
            "first_name": "John",
            "last_name": "Smith",
            "accepted_document_ids": await auth.documents(),
        },
    )
    assert response.status_code == 200


async def refresh(auth: Auth, token: str, device: str = DEVICE) -> httpx2.Response:
    return await auth.post(
        "/token/refresh", {"refresh_token": token, "device_id": device}
    )


async def cleanup(auth: Auth) -> dict[str, int]:
    engine = create_engine(auth.settings)
    try:
        return await delete_expired_credentials(
            create_session_factory(engine), auth.settings
        )
    finally:
        await engine.dispose()


async def stored(auth: Auth, model: type) -> int:
    auth.db.expire_all()
    count = await auth.db.scalar(select(func.count()).select_from(model)) or 0
    await auth.db.rollback()
    return count


async def test_cleanup_deletes_expired_codes_and_finished_sessions(
    auth: Auth,
) -> None:
    other, expiring = str(uuid4()), str(uuid4())
    with time_machine.travel(clock.now(), tick=False) as travel:
        live = await auth.login()
        signed_out = await auth.login(device_id=other)
        headers = {"Authorization": "Bearer " + signed_out["access_token"]}
        assert (await auth.post("/sign-out", **headers)).status_code == 204
        await auth.login(device_id=expiring)
        unused_code = await auth.code("teacher@staff.example")
        assert unused_code
        assert await stored(auth, SignInCode) == 2

        # A code is kept for a day after it expires; sessions are live.
        travel.shift(timedelta(days=1))
        assert await cleanup(auth) == {
            "sign_in_codes": 0,
            "sessions": 0,
            "refresh_tokens": 0,
        }
        travel.shift(timedelta(minutes=10))
        assert (await cleanup(auth))["sign_in_codes"] == 2

        # The revoked session is deleted a week after sign-out.
        travel.shift(timedelta(days=7))
        assert await cleanup(auth) == {
            "sign_in_codes": 0,
            "sessions": 1,
            "refresh_tokens": 1,
        }
        assert (
            await refresh(auth, signed_out["refresh_token"], other)
        ).status_code == 401

        # The live chain rotates; the unused one expires after 30 days and
        # is deleted a week later. A repeated run deletes nothing.
        first = (await refresh(auth, live["refresh_token"])).json()
        travel.shift(timedelta(days=29))
        assert await cleanup(auth) == {
            "sign_in_codes": 0,
            "sessions": 1,
            "refresh_tokens": 1,
        }
        assert await cleanup(auth) == {
            "sign_in_codes": 0,
            "sessions": 0,
            "refresh_tokens": 0,
        }
        assert await stored(auth, Session) == 1

        # The used token of the live chain outlived its own expiry and still
        # reveals theft: its reuse revokes the chain.
        assert (await refresh(auth, live["refresh_token"])).status_code == 401
        assert (await refresh(auth, first["refresh_token"])).status_code == 401
        device = await auth.db.scalar(select(Session))
        assert device is not None
        assert device.revoked_at is not None


async def test_cleanup_prunes_used_tokens_of_live_chain(auth: Auth) -> None:
    with time_machine.travel(clock.now(), tick=False) as travel:
        tokens = await auth.login()
        chain = [tokens["refresh_token"]]
        # Rotate every 20 days for 80 days: the chain stays live.
        for _ in range(4):
            travel.shift(timedelta(days=20))
            response = await refresh(auth, chain[-1])
            assert response.status_code == 200
            chain.append(response.json()["refresh_token"])
        # Tokens issued at day 0 and 20 expired more than 30 days ago.
        assert await cleanup(auth) == {
            "sign_in_codes": 1,
            "sessions": 0,
            "refresh_tokens": 2,
        }
        assert await stored(auth, RefreshToken) == 3
        # A pruned token is rejected; one within the window revokes the chain.
        assert (await refresh(auth, chain[0])).status_code == 401
        response = await refresh(auth, chain[-1])
        assert response.status_code == 200
        assert (await refresh(auth, chain[3])).status_code == 401
        latest = response.json()["refresh_token"]
        assert (await refresh(auth, latest)).status_code == 401


async def test_parallel_cleanups_delete_each_record_once(auth: Auth) -> None:
    with time_machine.travel(clock.now(), tick=False) as travel:
        # Three sign-ins: the e-mail rate limit allows no more.
        for _ in range(3):
            tokens = await auth.login(device_id=str(uuid4()))
            headers = {"Authorization": "Bearer " + tokens["access_token"]}
            assert (await auth.post("/sign-out", **headers)).status_code == 204
        travel.shift(timedelta(days=8))
        results = await asyncio.gather(*(cleanup(auth) for _ in range(4)))
    assert sum(r["sessions"] for r in results) == 3
    assert sum(r["refresh_tokens"] for r in results) == 3
    assert sum(r["sign_in_codes"] for r in results) == 1
    assert await stored(auth, Session) == 0
    assert await stored(auth, RefreshToken) == 0


@pytest.mark.parametrize(("offset", "deleted"), [(-1, 1), (0, 1), (1, 0)])
@pytest.mark.parametrize("state", ["expired", "revoked", "active"])
async def test_session_retention_boundary_keeps_live_sessions(
    auth: Auth, offset: int, deleted: int, state: str
) -> None:
    now = datetime(2025, 3, 1, 12, tzinfo=UTC)
    with time_machine.travel(now, tick=False):
        tokens = await auth.login()
        cutoff = now - auth.settings.session_retention
        boundary = cutoff + timedelta(microseconds=offset)
        await auth.db.execute(update(Session).values(created_at=cutoff))
        await auth.db.execute(
            update(RefreshToken).values(
                expires_at=(now + timedelta(days=1) if state == "active" else boundary)
            )
        )
        if state == "revoked":
            await auth.db.execute(update(Session).values(revoked_at=boundary))
            await auth.db.execute(
                update(RefreshToken).values(expires_at=now + timedelta(days=1))
            )
        await auth.db.commit()
        expected = 0 if state == "active" else deleted
        counts = await cleanup(auth)
        assert counts["sessions"] == expected
        assert counts["refresh_tokens"] == expected
        assert await stored(auth, Session) == 1 - expected
        assert await stored(auth, RefreshToken) == 1 - expected
        if state == "active":
            assert (await refresh(auth, tokens["refresh_token"])).status_code == 200


async def test_cleanup_skips_session_locked_by_concurrent_refresh(auth: Auth) -> None:
    with time_machine.travel(clock.now(), tick=False) as travel:
        tokens = await auth.login()
        travel.shift(timedelta(days=40))
        device = await auth.db.scalar(select(Session).with_for_update())
        assert device is not None
        assert (await asyncio.wait_for(cleanup(auth), timeout=5))["sessions"] == 0
        await auth.db.execute(
            update(RefreshToken).values(expires_at=clock.now() + timedelta(days=1))
        )
        await auth.db.commit()
        assert (await cleanup(auth))["sessions"] == 0
        assert (await refresh(auth, tokens["refresh_token"])).status_code == 200


async def test_credential_cleanup_catches_up_with_bounded_batches(auth: Auth) -> None:
    with time_machine.travel(clock.now(), tick=False) as travel:
        for _ in range(3):
            tokens = await auth.login(device_id=str(uuid4()))
            headers = {"Authorization": "Bearer " + tokens["access_token"]}
            assert (await auth.post("/sign-out", **headers)).status_code == 204
        travel.shift(timedelta(days=8))
        auth.settings = auth.settings.model_copy(
            update={"cleanup_batch_size": 1, "cleanup_max_batches": 2}
        )
        for expected in (2, 1, 0):
            counts = await cleanup(auth)
            assert counts["sessions"] == expected
            assert counts["refresh_tokens"] == expected
        assert await stored(auth, Session) == 0


def test_retention_settings() -> None:
    settings = Settings.model_validate(
        {
            "sign_in_code_retention": "PT0S",
            "refresh_token_reuse_window": "P60D",
            "session_retention": "P1D",
        }
    )
    assert settings.sign_in_code_retention == timedelta(0)
    assert settings.refresh_token_reuse_window == timedelta(days=60)
    assert settings.session_retention == timedelta(days=1)
    with pytest.raises(ValidationError):
        Settings(session_retention=timedelta(days=-1))
