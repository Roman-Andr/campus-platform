"""Student web cookies and Origin enforcement on PostgreSQL and Redis."""

import json
from http.cookies import SimpleCookie
from uuid import uuid4

import httpx2
import pytest

from campus.api.app import create_app
from campus.core.config import Settings
from campus.modules.identity.api import WEB_COOKIE, WEB_COOKIE_PATH
from tests import test_identity
from tests.test_identity import EMAIL, Auth
from tests.web_app import serve

auth = test_identity.auth

ORIGIN = "https://campus.example"
FOREIGN = "https://campus.example.invalid"
HEADERS = {"X-Client-Platform": "web", "Origin": ORIGIN}


@pytest.fixture(autouse=True)
def web_origin_env(monkeypatch: pytest.MonkeyPatch, isolated_environment: None) -> None:
    del isolated_environment
    monkeypatch.setenv("CAMPUS_WEB_ALLOWED_ORIGINS", json.dumps([ORIGIN]))


def refresh_cookie(response: httpx2.Response, *, max_age: int) -> str:
    assert response.headers["cache-control"] == "no-store"
    cookie = SimpleCookie(response.headers["set-cookie"])[WEB_COOKIE]
    assert cookie["httponly"]
    assert cookie["secure"]
    assert cookie["samesite"] == "strict"
    assert cookie["path"] == WEB_COOKIE_PATH
    assert not cookie["domain"]
    assert 0 <= max_age - int(cookie["max-age"]) <= 1
    return cookie.value


def problem(response: httpx2.Response, status: int, code: str) -> None:
    assert response.status_code == status, response.text
    assert response.headers["content-type"] == "application/problem+json"
    assert response.json()["code"] == code
    assert "set-cookie" not in response.headers


@pytest.mark.parametrize("route", ["sign-in", "refresh", "sign-out"])
@pytest.mark.parametrize("origin", [None, "null", FOREIGN])
async def test_web_cookie_routes_require_origin(
    auth: Auth, route: str, origin: str | None
) -> None:
    headers = {"X-Client-Platform": "web", "Cookie": f"{WEB_COOKIE}=unknown"}
    if origin is not None:
        headers["Origin"] = origin
    response = await auth.post(f"/web/{route}", {}, **headers)
    problem(response, 403, "forbidden")


async def test_web_sign_in_rotation_and_sign_out(auth: Auth) -> None:
    max_age = int(auth.settings.refresh_token_ttl.total_seconds())
    device = {"device_id": str(uuid4())}
    data = {
        **device,
        "email": EMAIL,
        "code": await auth.code(),
        "accepted_document_ids": await auth.documents(),
        "first_name": "Анна",
        "last_name": "Петрова",
    }
    problem(await auth.post("/sign-in", data, **HEADERS), 403, "forbidden")
    problem(await auth.post("/web/sign-in", data, Origin=ORIGIN), 403, "forbidden")
    signed_in = await auth.post("/web/sign-in", data, **HEADERS)
    assert signed_in.status_code == 200, signed_in.text
    assert "access_token" in signed_in.json()
    assert "refresh_token" not in signed_in.json()
    original = refresh_cookie(signed_in, max_age=max_age)
    original_headers = {**HEADERS, "Cookie": f"{WEB_COOKIE}={original}"}

    native_body = {"refresh_token": original, **device}
    problem(await auth.post("/token/refresh", native_body, **HEADERS), 403, "forbidden")
    problem(
        await auth.post("/token/refresh", native_body), 401, "refresh_token_invalid"
    )
    problem(
        await auth.post(
            "/web/refresh", {"device_id": str(uuid4())}, **original_headers
        ),
        401,
        "refresh_token_invalid",
    )

    key = str(uuid4())
    sends = {**original_headers, "Idempotency-Key": key}
    rotated = await auth.post("/web/refresh", device, **sends)
    assert rotated.status_code == 200, rotated.text
    assert "refresh_token" not in rotated.json()
    current = refresh_cookie(rotated, max_age=max_age)
    assert current != original
    replay = await auth.post("/web/refresh", device, **sends)
    assert replay.headers["idempotent-replayed"] == "true"
    assert refresh_cookie(replay, max_age=max_age) == current
    problem(
        await auth.post("/web/refresh", device, **{**sends, "Origin": FOREIGN}),
        403,
        "forbidden",
    )
    problem(
        await auth.post("/web/refresh", device, **HEADERS),
        401,
        "refresh_token_invalid",
    )

    current_headers = {**HEADERS, "Cookie": f"{WEB_COOKIE}={current}"}
    signed_out = await auth.post("/web/sign-out", device, **current_headers)
    assert signed_out.status_code == 204
    assert refresh_cookie(signed_out, max_age=0) == ""
    problem(
        await auth.post("/web/refresh", device, **current_headers),
        401,
        "refresh_token_invalid",
    )


@pytest.mark.parametrize(
    ("origin", "status"),
    [(ORIGIN, 200), ("https://admin.example", 200), (FOREIGN, 400)],
)
async def test_cors_uses_configured_origins(origin: str, status: int) -> None:
    settings = Settings(
        web_allowed_origins=[ORIGIN], panel_allowed_origins=["https://admin.example"]
    )
    async with serve(create_app(settings)) as client:
        response = await client.options(
            f"{WEB_COOKIE_PATH}/refresh",
            headers={
                "Origin": origin,
                "Access-Control-Request-Method": "POST",
                "Access-Control-Request-Headers": (
                    "Content-Type, Idempotency-Key, X-Client-Platform, X-Client-Version"
                ),
            },
        )
    assert response.status_code == status
    assert response.headers.get("access-control-allow-origin") == (
        origin if status == 200 else None
    )
    if status == 200:
        assert response.headers["access-control-allow-credentials"] == "true"
        assert "origin" in response.headers["vary"].lower().split(", ")
