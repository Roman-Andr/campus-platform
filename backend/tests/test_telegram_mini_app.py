"""Exercise fixture-signed Telegram launches through the student web API."""

import hashlib
import hmac
import json
from asyncio import gather
from datetime import timedelta
from urllib.parse import parse_qsl, urlencode
from uuid import uuid4

import httpx2
import pytest
from sqlalchemy import select

from campus.core import clock
from campus.core.audit import AuditRecord
from campus.modules.identity.api import WEB_COOKIE
from campus.modules.identity.models import TelegramLaunchUse
from tests import test_identity, test_student_web_auth
from tests.test_identity import EMAIL, Auth
from tests.test_student_web_auth import FOREIGN, HEADERS, problem, refresh_cookie

auth = test_identity.auth
web_origin_env = test_student_web_auth.web_origin_env
BOT_TOKEN = "123456:fixture-only"  # noqa: S105 - fake BotFather secret
SIGN_IN = "/web/telegram/sign-in"
LINK = "/api/v1/me/telegram"


@pytest.fixture(autouse=True)
def telegram_token_env(monkeypatch: pytest.MonkeyPatch, web_origin_env: None) -> None:
    del web_origin_env
    monkeypatch.setenv("CAMPUS_TELEGRAM_BOT_TOKEN", BOT_TOKEN)


def signed_launch(
    user_id: int = 123456789,
    *,
    age: timedelta = timedelta(),
    token: str = BOT_TOKEN,
) -> str:
    fields = {
        "auth_date": str(int((clock.now() - age).timestamp())),
        "query_id": uuid4().hex,
        "signature": "fixture-ed25519-signature",
        "user": json.dumps({"id": user_id, "first_name": "Тест"}),
    }
    message = "\n".join(sorted(f"{field}={value}" for field, value in fields.items()))
    secret = hmac.new(b"WebAppData", token.encode(), hashlib.sha256).digest()
    return urlencode(
        {
            **fields,
            "hash": hmac.new(secret, message.encode(), hashlib.sha256).hexdigest(),
        }
    )


def member_headers(access_token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {access_token}", "Idempotency-Key": str(uuid4())}


async def telegram_status(auth: Auth, access_token: str) -> dict[str, bool]:
    result = await auth.client.get(LINK, headers=member_headers(access_token))
    assert result.status_code == 200, result.text
    data: dict[str, bool] = result.json()
    return data


@pytest.mark.parametrize(
    ("age", "token", "expected"),
    [
        (timedelta(), "fixture-wrong-token", "telegram_launch_invalid"),
        (timedelta(minutes=6), BOT_TOKEN, "telegram_launch_expired"),
        (-timedelta(minutes=1), BOT_TOKEN, "telegram_launch_expired"),
    ],
)
async def test_launch_signature_and_configured_freshness(
    auth: Auth, age: timedelta, token: str, expected: str
) -> None:
    auth.app.state.settings = auth.settings.model_copy(
        update={"telegram_init_data_max_age": timedelta(minutes=5)}
    )
    body = {"init_data": signed_launch(age=age, token=token), "device_id": str(uuid4())}
    problem(await auth.post(SIGN_IN, body, **HEADERS), 401, expected)


@pytest.mark.parametrize("suffix", ["&user=duplicate", "&hash=%FF", ""])
async def test_malformed_launch_is_a_problem(auth: Auth, suffix: str) -> None:
    launch = signed_launch() + suffix if suffix else "hash=%C3%A9"
    result = await auth.post(
        SIGN_IN, {"init_data": launch, "device_id": str(uuid4())}, **HEADERS
    )
    problem(result, 401, "telegram_launch_invalid")


async def test_disabled_and_foreign_origin(auth: Auth) -> None:
    body = {"init_data": signed_launch(), "device_id": str(uuid4())}
    problem(await auth.post(SIGN_IN, body), 403, "forbidden")
    problem(
        await auth.post(SIGN_IN, body, **{**HEADERS, "Origin": FOREIGN}),
        403,
        "forbidden",
    )
    auth.app.state.settings = auth.settings.model_copy(
        update={"telegram_bot_token": None}
    )
    problem(await auth.post(SIGN_IN, body, **HEADERS), 503, "telegram_sign_in_disabled")


async def test_first_email_sign_in_links_then_telegram_signs_in(auth: Auth) -> None:
    first_launch = signed_launch()
    device_id = str(uuid4())
    problem(
        await auth.post(
            SIGN_IN, {"init_data": first_launch, "device_id": device_id}, **HEADERS
        ),
        404,
        "telegram_account_unlinked",
    )
    sign_in = {
        "email": EMAIL,
        "device_id": device_id,
        "accepted_document_ids": await auth.documents(),
        "first_name": "Анна",
        "last_name": "Петрова",
        "telegram_init_data": first_launch,
    }
    code = await auth.code()
    wrong_code = "999999" if code != "999999" else "000000"
    problem(
        await auth.post("/web/sign-in", {**sign_in, "code": wrong_code}, **HEADERS),
        401,
        "sign_in_code_invalid",
    )
    first = await auth.post("/web/sign-in", {**sign_in, "code": code}, **HEADERS)
    assert first.status_code == 200, first.text
    assert await telegram_status(auth, first.json()["access_token"]) == {
        "enabled": True,
        "linked": True,
    }
    problem(
        await auth.post(
            SIGN_IN, {"init_data": first_launch, "device_id": device_id}, **HEADERS
        ),
        409,
        "telegram_launch_replayed",
    )
    body = {"init_data": signed_launch(), "device_id": device_id}
    headers = {**HEADERS, "Idempotency-Key": str(uuid4())}
    second = await auth.post(SIGN_IN, body, **headers)
    assert second.status_code == 200, second.text
    assert second.json()["user"]["id"] == first.json()["user"]["id"]
    assert "refresh_token" not in second.json()
    cookie = refresh_cookie(
        second, max_age=int(auth.settings.refresh_token_ttl.total_seconds())
    )
    problem(await auth.post(SIGN_IN, body, **headers), 409, "telegram_launch_replayed")

    equivalent_launch = urlencode(list(reversed(parse_qsl(body["init_data"]))))
    problem(
        await auth.post(SIGN_IN, {**body, "init_data": equivalent_launch}, **HEADERS),
        409,
        "telegram_launch_replayed",
    )
    refresh = {"device_id": device_id, "telegram_init_data": body["init_data"]}
    cookie_headers = {**HEADERS, "Cookie": f"{WEB_COOKIE}={cookie}"}
    resumed = await auth.post("/web/refresh", refresh, **cookie_headers)
    assert resumed.status_code == 200, resumed.text
    assert resumed.json()["user"]["id"] == first.json()["user"]["id"]

    deleted = await auth.client.delete(
        LINK, headers=member_headers(resumed.json()["access_token"])
    )
    assert deleted.status_code == 204, deleted.text
    assert not (await telegram_status(auth, resumed.json()["access_token"]))["linked"]
    problem(
        await auth.post(SIGN_IN, {**body, "init_data": signed_launch()}, **HEADERS),
        404,
        "telegram_account_unlinked",
    )

    journal = (
        await auth.db.scalars(
            select(AuditRecord)
            .where(AuditRecord.action.like("identity.telegram.%"))
            .order_by(AuditRecord.occurred_at)
        )
    ).all()
    assert [(event.action, event.after) for event in journal] == [
        ("identity.telegram.link", {"linked": True}),
        ("identity.telegram.unlink", {"linked": False}),
    ]
    assert len((await auth.db.scalars(select(TelegramLaunchUse))).all()) == 2


async def test_recovery_will_not_rotate_another_accounts_cookie(auth: Auth) -> None:
    first = await auth.login()
    link_launch = signed_launch()
    linked = await auth.client.put(
        LINK,
        json={"init_data": link_launch},
        headers=member_headers(first["access_token"]),
    )
    assert linked.status_code == 204

    address = "second@university.example"
    device = {"device_id": str(uuid4())}
    signed_in = await auth.post(
        "/web/sign-in",
        {
            **device,
            "email": address,
            "code": await auth.code(address),
            "accepted_document_ids": await auth.documents(),
            "first_name": "Second",
            "last_name": "Member",
        },
        **HEADERS,
    )
    assert signed_in.status_code == 200, signed_in.text
    cookie = refresh_cookie(
        signed_in, max_age=int(auth.settings.refresh_token_ttl.total_seconds())
    )
    headers = {**HEADERS, "Cookie": f"{WEB_COOKIE}={cookie}"}
    problem(
        await auth.post(
            "/web/refresh", {**device, "telegram_init_data": link_launch}, **headers
        ),
        401,
        "refresh_token_invalid",
    )
    assert (await auth.post("/web/refresh", device, **headers)).status_code == 200


@pytest.mark.parametrize("same_campus_account", [True, False])
async def test_parallel_links_only_one_wins(
    auth: Auth, same_campus_account: bool
) -> None:
    first = (await auth.login())["access_token"]
    second = (
        first
        if same_campus_account
        else (await auth.login(email="second@university.example"))["access_token"]
    )

    async def link(token: str, telegram_user_id: int) -> httpx2.Response:
        return await auth.client.put(
            LINK,
            json={"init_data": signed_launch(telegram_user_id)},
            headers=member_headers(token),
        )

    replies = await gather(
        link(first, 1000), link(second, 1001 if same_campus_account else 1000)
    )
    assert sorted(reply.status_code for reply in replies) == [204, 409]
    problem(
        next(reply for reply in replies if reply.status_code == 409),
        409,
        "telegram_link_conflict",
    )


async def test_link_requires_a_campus_session(auth: Auth) -> None:
    headers = {"Idempotency-Key": str(uuid4())}
    problem(await auth.client.get(LINK), 401, "unauthorized")
    problem(await auth.client.delete(LINK, headers=headers), 401, "unauthorized")
    problem(
        await auth.client.put(
            LINK, json={"init_data": signed_launch()}, headers=headers
        ),
        401,
        "unauthorized",
    )
