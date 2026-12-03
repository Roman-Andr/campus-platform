"""TOTP second factor of moderators and administrators and the short web
panel session (#72), on PostgreSQL and Redis with a controlled clock."""

import asyncio
from collections.abc import Iterator
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from typing import Any
from uuid import UUID, uuid4

import httpx2
import pyotp
import pytest
import time_machine
from pydantic import SecretStr
from sqlalchemy import func, select

from campus.api.app import create_app
from campus.core import clock
from campus.core.audit import AuditRecord
from campus.core.config import Settings
from campus.core.logging import configure_logging
from campus.core.sealing import Keyring, SealedValueUnreadableError
from campus.core.web import api_router
from campus.modules.identity import (
    RecoveryCode,
    Role,
    RoleAssignment,
    SecondFactor,
    Session,
    admin_router,
)
from campus.modules.identity.api import PANEL_COOKIE
from campus.modules.identity.second_factor import match_totp
from tests import test_profile
from tests.panel import session_id
from tests.test_identity import Auth
from tests.test_profile import Places

auth = test_profile.auth
places = test_profile.places

ORIGIN = "http://test"
PANEL_AUTH = "/api/v1/auth/panel"
FACTOR = "/api/v1/auth/second-factor"
PROBE = "/api/v1/admin/second-factor-probe"
START = datetime(2027, 1, 11, 9, 0, 7, tzinfo=UTC)
STEP = timedelta(seconds=30)


@dataclass
class Panel:
    """A device session of the web panel (or of the app, ``platform``)."""

    auth: Auth
    email: str
    tokens: dict[str, Any]
    device_id: str
    platform: str = "admin"
    cookie: str | None = None

    @property
    def headers(self) -> dict[str, str]:
        return {
            "X-Client-Platform": self.platform,
            "X-Client-Version": "1.2.0",
            "Authorization": "Bearer " + self.tokens["access_token"],
        }

    @property
    def user_id(self) -> UUID:
        return UUID(self.tokens["user"]["id"])

    async def get(self, path: str) -> httpx2.Response:
        return await self.auth.client.get(path, headers=self.headers)

    async def send(
        self,
        method: str,
        path: str,
        body: dict[str, Any] | None = None,
        *,
        key: str | None = None,
    ) -> httpx2.Response:
        return await self.auth.client.request(
            method,
            path,
            json=body,
            headers={**self.headers, "Idempotency-Key": key or str(uuid4())},
        )

    async def refresh(self) -> httpx2.Response:
        panel = self.platform == "admin"
        data = {"device_id": self.device_id}
        headers = {
            "X-Client-Platform": self.platform,
            "X-Client-Version": "1.2.0",
            "Idempotency-Key": str(uuid4()),
        }
        if panel:
            headers.update(
                {"Origin": ORIGIN, "Cookie": f"{PANEL_COOKIE}={self.cookie}"}
            )
        else:
            data["refresh_token"] = self.tokens["refresh_token"]
        response = await self.auth.client.post(
            f"{PANEL_AUTH}/refresh" if panel else "/api/v1/auth/token/refresh",
            json=data,
            headers=headers,
        )
        if response.status_code == 200:
            self.tokens = response.json()
            self.cookie = response.cookies.get(PANEL_COOKIE)
        return response


async def sign_in(auth: Auth, email: str, *, platform: str = "admin") -> Panel:
    """Sign in with an e-mail code from the given client platform."""
    accepted = await auth.documents()
    code = await auth.code(email)
    device_id = str(uuid4())
    response = await auth.client.post(
        f"{PANEL_AUTH}/sign-in" if platform == "admin" else "/api/v1/auth/sign-in",
        json={
            "email": email,
            "code": code,
            "device_id": device_id,
            "accepted_document_ids": accepted,
            "first_name": "Анна",
            "last_name": "Петрова",
        },
        headers={
            "Idempotency-Key": str(uuid4()),
            "X-Client-Platform": platform,
            "X-Client-Version": "1.2.0",
            "Origin": ORIGIN,
        },
    )
    assert response.status_code == 200, response.text
    return Panel(
        auth,
        email,
        response.json(),
        device_id,
        platform,
        response.cookies.get(PANEL_COOKIE),
    )


async def staff(auth: Auth, email: str, role: Role | None) -> Panel:
    panel = await sign_in(auth, email)
    if role is not None:
        auth.db.add(RoleAssignment(user_id=panel.user_id, role=role))
        await auth.db.commit()
    return panel


def problem(response: httpx2.Response, status: int, code: str) -> None:
    assert response.status_code == status, response.text
    assert response.headers["content-type"] == "application/problem+json"
    assert response.json()["code"] == code


@pytest.fixture
def probe(auth: Auth) -> None:
    """A panel route reachable by moderators and administrators."""
    router = admin_router()
    nested = api_router()

    @nested.get("/second-factor-probe")
    async def second_factor_probe() -> dict[str, str]:
        return {"ok": "yes"}

    router.include_router(nested)
    auth.app.include_router(router, prefix="/api/v1")


@pytest.fixture
def frozen() -> Iterator[time_machine.Traveller]:
    """A controlled clock in the middle of a TOTP step."""
    with time_machine.travel(START, tick=False) as traveller:
        yield traveller


async def enroll(panel: Panel, *, key: str | None = None) -> tuple[str, list[str]]:
    """Connect the second factor; return the secret and recovery codes."""
    started = await panel.send("POST", FACTOR + "/enrollment")
    assert started.status_code == 201, started.text
    secret = started.json()["secret"]
    confirmed = await panel.send(
        "POST",
        FACTOR + "/enrollment/confirm",
        {"code": pyotp.TOTP(secret).at(clock.now())},
        key=key,
    )
    assert confirmed.status_code == 200, confirmed.text
    return secret, confirmed.json()["codes"]


async def verify(panel: Panel, code: str) -> httpx2.Response:
    return await panel.send("POST", FACTOR + "/verify", {"code": code})


def totp(secret: str) -> str:
    return pyotp.TOTP(secret).at(clock.now())


async def factor_row(auth: Auth, user_id: UUID) -> SecondFactor | None:
    await auth.db.rollback()
    return await auth.db.scalar(
        select(SecondFactor).where(SecondFactor.user_id == user_id)
    )


async def device_row(auth: Auth, panel: Panel) -> Session:
    await auth.db.rollback()
    device = await auth.db.get(Session, session_id(panel.tokens))
    assert device is not None
    return device


# Access to the panel


@pytest.mark.usefixtures("probe", "frozen")
@pytest.mark.parametrize("role", [Role.MODERATOR, Role.ADMINISTRATOR])
async def test_panel_requires_a_passed_second_factor(auth: Auth, role: Role) -> None:
    email = f"{role}@staff.example"
    panel = await staff(auth, email, role)
    problem(await panel.get(PROBE), 403, "second_factor_required")
    status = (await panel.get(FACTOR)).json()
    assert status == {"enrolled": False, "passed": False, "recovery_codes_left": 0}

    secret, _codes = await enroll(panel)
    assert (await panel.get(PROBE)).status_code == 200
    assert (await panel.get(FACTOR)).json() == {
        "enrolled": True,
        "passed": True,
        "recovery_codes_left": 10,
    }

    # A new web panel sign-in passes the second factor anew.
    later = await sign_in(auth, email)
    problem(await later.get(PROBE), 403, "second_factor_required")
    problem(
        await later.send("POST", FACTOR + "/recovery-codes", {"code": "000000"}),
        403,
        "second_factor_required",
    )
    with time_machine.travel(START + STEP, tick=False):
        assert (await verify(later, totp(secret))).status_code == 204
        assert (await later.get(PROBE)).status_code == 200

    # The app is not the web panel, whatever the second factor.
    app = await sign_in(auth, email, platform="android")
    problem(await app.get(PROBE), 403, "panel_session_required")
    problem(await app.get(FACTOR), 403, "panel_session_required")


@pytest.mark.usefixtures("probe", "frozen")
@pytest.mark.parametrize(
    "email",
    ["student@university.example", "headman@university.example", "t@staff.example"],
)
async def test_users_without_staff_roles_have_no_second_factor(
    auth: Auth, places: Places, email: str
) -> None:
    panel = await sign_in(auth, email)
    if email.startswith("headman"):
        auth.db.add(
            RoleAssignment(
                user_id=panel.user_id, role=Role.HEADMAN, dormitory_id=places.dubki
            )
        )
        await auth.db.commit()
    problem(await panel.get(PROBE), 403, "forbidden")
    problem(await panel.get(FACTOR), 403, "forbidden")
    problem(await panel.send("POST", FACTOR + "/enrollment"), 403, "forbidden")
    problem(await verify(panel, "123456"), 403, "forbidden")
    assert await factor_row(auth, panel.user_id) is None


# Enrollment and recovery codes


@pytest.mark.usefixtures("probe", "frozen")
async def test_enrollment_stores_only_sealed_secret_and_code_hashes(
    auth: Auth,
) -> None:
    panel = await staff(auth, "admin@staff.example", Role.ADMINISTRATOR)
    started = await panel.send("POST", FACTOR + "/enrollment")
    assert started.status_code == 201, started.text
    body = started.json()
    secret = body["secret"]
    assert body["otpauth_uri"].startswith("otpauth://totp/Campus:admin%40staff.example")
    assert f"secret={secret}" in body["otpauth_uri"]
    assert "issuer=Campus" in body["otpauth_uri"]

    # Starting again replaces the unconfirmed secret.
    again = await panel.send("POST", FACTOR + "/enrollment")
    assert again.status_code == 201
    old_secret, secret = secret, again.json()["secret"]
    assert secret != old_secret
    problem(
        await panel.send(
            "POST", FACTOR + "/enrollment/confirm", {"code": totp(old_secret)}
        ),
        400,
        "second_factor_code_invalid",
    )

    key = str(uuid4())
    confirmed = await panel.send(
        "POST", FACTOR + "/enrollment/confirm", {"code": totp(secret)}, key=key
    )
    assert confirmed.status_code == 200, confirmed.text
    codes = confirmed.json()["codes"]
    assert len(codes) == len(set(codes)) == 10

    factor = await factor_row(auth, panel.user_id)
    assert factor is not None
    assert factor.confirmed_at is not None
    assert secret.encode() not in factor.secret_sealed
    rows = list(
        await auth.db.scalars(
            select(RecoveryCode).where(RecoveryCode.user_id == panel.user_id)
        )
    )
    assert len(rows) == 10
    stored = {row.code_hash for row in rows}
    for code in codes:
        assert code not in stored
        assert code.replace("-", "") not in stored

    # A repeat with the same key replays the response: no new codes.
    replay = await panel.send(
        "POST", FACTOR + "/enrollment/confirm", {"code": totp(secret)}, key=key
    )
    assert replay.status_code == 200
    assert replay.headers["Idempotent-Replayed"] == "true"
    assert replay.json()["codes"] == codes
    await auth.db.rollback()
    assert {
        row.code_hash
        for row in await auth.db.scalars(
            select(RecoveryCode).where(RecoveryCode.user_id == panel.user_id)
        )
    } == stored

    problem(
        await panel.send("POST", FACTOR + "/enrollment"), 409, "second_factor_enrolled"
    )
    problem(
        await panel.send(
            "POST", FACTOR + "/enrollment/confirm", {"code": totp(secret)}
        ),
        409,
        "second_factor_enrolled",
    )


@pytest.mark.usefixtures("frozen")
async def test_verify_before_enrollment_is_a_conflict(auth: Auth) -> None:
    panel = await staff(auth, "moderator@staff.example", Role.MODERATOR)
    problem(await verify(panel, "123456"), 409, "second_factor_not_enrolled")
    problem(
        await panel.send("POST", FACTOR + "/enrollment/confirm", {"code": "123456"}),
        409,
        "second_factor_not_enrolled",
    )


@pytest.mark.usefixtures("probe", "frozen")
async def test_each_recovery_code_is_accepted_once(auth: Auth) -> None:
    email = "moderator@staff.example"
    panel = await staff(auth, email, Role.MODERATOR)
    _secret, codes = await enroll(panel)

    first = await sign_in(auth, email)
    assert (await verify(first, codes[0])).status_code == 204
    assert (await first.get(PROBE)).status_code == 200
    assert (await first.get(FACTOR)).json()["recovery_codes_left"] == 9

    second = await sign_in(auth, email)
    problem(await verify(second, codes[0]), 400, "second_factor_code_invalid")
    # Case, spaces and the hyphen do not matter.
    typed = " " + codes[1].replace("-", "").upper() + " "
    assert (await verify(second, typed)).status_code == 204
    await auth.db.rollback()
    used = await auth.db.scalar(
        select(func.count()).where(
            RecoveryCode.user_id == panel.user_id, RecoveryCode.used_at.is_not(None)
        )
    )
    assert used == 2


@pytest.mark.usefixtures("frozen")
async def test_recovery_codes_are_reissued_with_a_totp_code(auth: Auth) -> None:
    panel = await staff(auth, "admin@staff.example", Role.ADMINISTRATOR)
    secret, codes = await enroll(panel)
    path = FACTOR + "/recovery-codes"

    # A recovery code is not enough, and the TOTP code of the enrollment is
    # already used.
    problem(
        await panel.send("POST", path, {"code": codes[0]}), 422, "validation_failed"
    )
    problem(
        await panel.send("POST", path, {"code": totp(secret)}),
        400,
        "second_factor_code_invalid",
    )
    with time_machine.travel(START + STEP, tick=False):
        reissued = await panel.send("POST", path, {"code": totp(secret)})
    assert reissued.status_code == 200, reissued.text
    fresh = reissued.json()["codes"]
    assert len(fresh) == 10
    assert not set(fresh) & set(codes)

    later = await sign_in(auth, "admin@staff.example")
    problem(await verify(later, codes[0]), 400, "second_factor_code_invalid")
    assert (await verify(later, fresh[0])).status_code == 204


# Wrong codes, attempts and reuse


@pytest.mark.usefixtures("probe")
async def test_wrong_codes_lock_input(
    auth: Auth, frozen: time_machine.Traveller
) -> None:
    email = "moderator@staff.example"
    panel = await staff(auth, email, Role.MODERATOR)
    secret, codes = await enroll(panel)
    frozen.shift(STEP)
    later = await sign_in(auth, email)
    right = totp(secret)
    wrong = "000000" if right != "000000" else "111111"

    # TOTP and recovery codes share one counter of five.
    for code in [wrong, "aaaaa-aaaaa", wrong, "not a code", wrong]:
        problem(await verify(later, code), 400, "second_factor_code_invalid")
    locked = await verify(later, right)
    problem(locked, 429, "second_factor_locked")
    assert int(locked.headers["Retry-After"]) == 15 * 60
    problem(await verify(later, codes[0]), 429, "second_factor_locked")
    problem(await later.get(PROBE), 403, "second_factor_required")

    frozen.shift(timedelta(minutes=15))
    assert (await later.refresh()).status_code == 200
    # The lock is over: the right code passes and resets the counter.
    assert (await verify(later, totp(secret))).status_code == 204
    factor = await factor_row(auth, panel.user_id)
    assert factor is not None
    assert factor.failed_attempts == 0
    assert factor.locked_until is None


@pytest.mark.usefixtures("frozen")
async def test_an_accepted_totp_code_is_not_accepted_again(auth: Auth) -> None:
    email = "admin@staff.example"
    panel = await staff(auth, email, Role.ADMINISTRATOR)
    secret, _codes = await enroll(panel)
    enrollment_code = totp(secret)

    later = await sign_in(auth, email)
    problem(await verify(later, enrollment_code), 400, "second_factor_code_invalid")
    with time_machine.travel(START + STEP, tick=False):
        code = totp(secret)
        assert (await verify(later, code)).status_code == 204
        third = await sign_in(auth, email)
        problem(await verify(third, code), 400, "second_factor_code_invalid")
    # The previous step's code is still within the window but older than the
    # accepted one.
    with time_machine.travel(START + 2 * STEP, tick=False):
        problem(await verify(third, code), 400, "second_factor_code_invalid")
        assert (await verify(third, totp(secret))).status_code == 204


@pytest.mark.usefixtures("frozen")
async def test_parallel_use_of_one_code_passes_once(auth: Auth) -> None:
    email = "admin@staff.example"
    panel = await staff(auth, email, Role.ADMINISTRATOR)
    secret, codes = await enroll(panel)
    with time_machine.travel(START + STEP, tick=False):
        code = totp(secret)
        results = await asyncio.gather(verify(panel, code), verify(panel, code))
    assert sorted(r.status_code for r in results) == [204, 400]
    results = await asyncio.gather(verify(panel, codes[0]), verify(panel, codes[0]))
    assert sorted(r.status_code for r in results) == [204, 400]


@pytest.mark.usefixtures("frozen")
async def test_parallel_wrong_codes_do_not_exceed_the_limit(auth: Auth) -> None:
    email = "moderator@staff.example"
    panel = await staff(auth, email, Role.MODERATOR)
    secret, _codes = await enroll(panel)
    right = totp(secret)
    wrong = "000000" if right != "000000" else "111111"
    results = await asyncio.gather(*(verify(panel, wrong) for _ in range(8)))
    statuses = sorted(r.status_code for r in results)
    assert statuses == [400] * 5 + [429] * 3
    factor = await factor_row(auth, panel.user_id)
    assert factor is not None
    assert factor.failed_attempts == 5
    assert factor.locked_until == START + timedelta(minutes=15)


# Session lifetime


async def test_panel_cookie_lifecycle_and_origin(auth: Auth) -> None:
    email = "moderator@staff.example"
    data = {
        "email": email,
        "code": await auth.code(email),
        "device_id": str(uuid4()),
        "first_name": "Анна",
        "last_name": "Петрова",
        "accepted_document_ids": await auth.documents(),
    }
    origin = "https://test"
    async with httpx2.AsyncClient(
        transport=httpx2.ASGITransport(app=auth.app),
        base_url=origin,
        headers={"X-Client-Platform": "admin", "X-Client-Version": "1.2.0"},
    ) as browser:
        key = str(uuid4())
        headers = {"Origin": origin, "Idempotency-Key": key}
        sign_in_url = f"{PANEL_AUTH}/sign-in"
        problem(
            await browser.post(
                sign_in_url, json=data, headers={"Idempotency-Key": key}
            ),
            403,
            "forbidden",
        )
        problem(
            await browser.post("/api/v1/auth/sign-in", json=data, headers=headers),
            403,
            "panel_session_required",
        )
        login = await browser.post(sign_in_url, json=data, headers=headers)
        assert login.status_code == 200, login.text
        assert "refresh_token" not in login.json()
        assert login.headers["Cache-Control"] == "no-store"
        attributes = login.headers["Set-Cookie"].lower().split("; ")[1:]
        assert {"secure", "httponly", "samesite=strict", f"path={PANEL_AUTH}"} <= set(
            attributes
        )
        first = browser.cookies[PANEL_COOKIE]
        assert (await browser.post(sign_in_url, json=data, headers=headers)).headers[
            "Idempotent-Replayed"
        ] == "true"

        refresh_url = f"{PANEL_AUTH}/refresh"
        body = {"device_id": data["device_id"]}
        headers["Idempotency-Key"] = str(uuid4())
        problem(
            await auth.post("/token/refresh", {**body, "refresh_token": first}),
            401,
            "refresh_token_invalid",
        )
        problem(
            await browser.post(
                refresh_url,
                json={**body, "refresh_token": "unexpected"},
                headers=headers,
            ),
            422,
            "validation_failed",
        )
        problem(
            await browser.post(
                refresh_url, json={"device_id": str(uuid4())}, headers=headers
            ),
            401,
            "refresh_token_invalid",
        )
        rotated = await browser.post(refresh_url, json=body, headers=headers)
        assert rotated.status_code == 200, rotated.text
        assert "refresh_token" not in rotated.json()
        assert browser.cookies[PANEL_COOKIE] != first
        for foreign in ("null", "https://other.test", "https://test.other.example"):
            rejected = await browser.post(
                refresh_url, json=body, headers={**headers, "Origin": foreign}
            )
            problem(rejected, 403, "forbidden")
            assert "Set-Cookie" not in rejected.headers
        for cookie in (first, browser.cookies[PANEL_COOKIE]):
            replay = await browser.post(
                refresh_url,
                json=body,
                headers={**headers, "Cookie": f"{PANEL_COOKIE}={cookie}"},
            )
            assert replay.status_code == 200, replay.text
            assert replay.headers["Idempotent-Replayed"] == "true"
            assert replay.json() == rotated.json()

        headers["Idempotency-Key"] = str(uuid4())
        tab_logout = await browser.post(
            f"{PANEL_AUTH}/sign-out",
            json=body,
            headers={
                **headers,
                "Cookie": "",
                "Authorization": f"Bearer {rotated.json()['access_token']}",
            },
        )
        assert tab_logout.status_code == 204, tab_logout.text
        assert "Set-Cookie" not in tab_logout.headers
        assert PANEL_COOKIE in browser.cookies
        headers["Idempotency-Key"] = str(uuid4())
        logout = await browser.post(
            f"{PANEL_AUTH}/sign-out", json=body, headers=headers
        )
        assert logout.status_code == 204, logout.text
        assert "Max-Age=0" in logout.headers["Set-Cookie"]
        assert PANEL_COOKIE not in browser.cookies
        headers["Idempotency-Key"] = str(uuid4())
        problem(
            await browser.post(refresh_url, json=body, headers=headers),
            401,
            "refresh_token_invalid",
        )
        problem(
            await browser.get(
                "/api/v1/me",
                headers={"Authorization": f"Bearer {rotated.json()['access_token']}"},
            ),
            401,
            "unauthorized",
        )


async def test_panel_cors_allows_credentials_only_for_configured_origins() -> None:
    origin = "https://panel.example.test"
    app = create_app(Settings(_env_file=None, panel_allowed_origins=[origin]))
    async with httpx2.AsyncClient(
        transport=httpx2.ASGITransport(app=app), base_url="https://api.example.test"
    ) as browser:
        for value, status in ((origin, 200), ("https://other.example.test", 400)):
            response = await browser.options(
                f"{PANEL_AUTH}/refresh",
                headers={
                    "Origin": value,
                    "Access-Control-Request-Method": "POST",
                    "Access-Control-Request-Headers": "content-type,idempotency-key",
                },
            )
            assert response.status_code == status, response.text
            if value == origin:
                assert response.headers["Access-Control-Allow-Origin"] == origin
                assert response.headers["Access-Control-Allow-Credentials"] == "true"
            else:
                assert "Access-Control-Allow-Origin" not in response.headers


@pytest.mark.usefixtures("probe")
async def test_panel_session_ends_after_idle_timeout(auth: Auth) -> None:
    with time_machine.travel(START, tick=False) as traveller:
        panel = await staff(auth, "admin@staff.example", Role.ADMINISTRATOR)
        await enroll(panel)
        # Activity keeps the session: each request moves the idle limit.
        for _ in range(3):
            traveller.shift(timedelta(minutes=14))
            assert (await panel.refresh()).status_code == 200
            assert (await panel.get(PROBE)).status_code == 200
        traveller.shift(timedelta(minutes=29, seconds=59))
        assert (await panel.refresh()).status_code == 200
        traveller.shift(timedelta(minutes=30))
        problem(await panel.refresh(), 401, "refresh_token_invalid")
        device = await device_row(auth, panel)
        assert device.revoked_at is not None


@pytest.mark.usefixtures("probe")
async def test_panel_session_ends_after_its_lifetime(auth: Auth) -> None:
    with time_machine.travel(START, tick=False) as traveller:
        panel = await staff(auth, "admin@staff.example", Role.ADMINISTRATOR)
        await enroll(panel)
        app = await sign_in(auth, "admin@staff.example", platform="android")
        for _ in range(28):  # 11 h 40 min of activity
            traveller.shift(timedelta(minutes=25))
            assert (await panel.refresh()).status_code == 200
            assert (await panel.get(PROBE)).status_code == 200
        # Still active, but twelve hours after the sign-in it ends even with
        # a live access token.
        traveller.move_to(START + timedelta(hours=12) - timedelta(minutes=1))
        assert (await panel.refresh()).status_code == 200
        assert (await panel.get(PROBE)).status_code == 200
        traveller.move_to(START + timedelta(hours=12))
        problem(await panel.get(PROBE), 401, "panel_session_expired")
        assert (await device_row(auth, panel)).revoked_at is not None
        problem(await panel.get("/api/v1/me"), 401, "unauthorized")
        problem(await panel.refresh(), 401, "refresh_token_invalid")
        # Sessions of the app keep the usual lifetime.
        assert (await app.refresh()).status_code == 200


# Reset by another administrator


@pytest.mark.usefixtures("probe", "frozen")
@pytest.mark.parametrize(
    ("actor", "status", "code"),
    [
        ("student", 403, "forbidden"),
        ("moderator", 403, "forbidden"),
        ("self", 403, "second_factor_reset_self"),
        ("administrator", 204, None),
    ],
)
async def test_reset_matrix(
    auth: Auth, actor: str, status: int, code: str | None
) -> None:
    target = await staff(auth, "target@staff.example", Role.MODERATOR)
    await enroll(target)
    app = await sign_in(auth, "target@staff.example", platform="android")
    if actor == "self":
        auth.db.add(RoleAssignment(user_id=target.user_id, role=Role.ADMINISTRATOR))
        await auth.db.commit()
        caller = target
    else:
        role = {"moderator": Role.MODERATOR, "administrator": Role.ADMINISTRATOR}
        caller = await staff(auth, f"{actor}@staff.example", role.get(actor))
        if actor != "student":
            with time_machine.travel(START + STEP, tick=False):
                await enroll(caller)
    path = f"/api/v1/admin/users/{target.user_id}/second-factor"
    response = await caller.send("DELETE", path)
    if code is not None:
        problem(response, status, code)
        assert await factor_row(auth, target.user_id) is not None
        return
    assert response.status_code == 204, response.text
    assert await factor_row(auth, target.user_id) is None
    await auth.db.rollback()
    assert (
        await auth.db.scalar(
            select(func.count()).where(RecoveryCode.user_id == target.user_id)
        )
        == 0
    )
    # The web panel sessions are revoked; the app session is kept.
    assert (await device_row(auth, target)).revoked_at is not None
    problem(await target.get(PROBE), 401, "unauthorized")
    assert (await device_row(auth, app)).revoked_at is None
    assert (await app.get("/api/v1/me")).status_code == 200
    record = await auth.db.scalar(
        select(AuditRecord).where(AuditRecord.action == "identity.second_factor.reset")
    )
    assert record is not None
    assert record.actor_id == caller.user_id
    assert record.object_id == target.user_id
    assert record.participant_ids == [target.user_id]
    assert record.before == {"enrolled": True}
    assert record.details == {"revoked_sessions": 1}

    # The user connects the second factor anew.
    with time_machine.travel(START + 2 * STEP, tick=False):
        again = await sign_in(auth, "target@staff.example")
        problem(await again.get(PROBE), 403, "second_factor_required")
        await enroll(again)
        assert (await again.get(PROBE)).status_code == 200
    problem(
        await caller.send("DELETE", f"/api/v1/admin/users/{uuid4()}/second-factor"),
        404,
        "not_found",
    )


@pytest.mark.usefixtures("probe", "frozen")
async def test_reset_without_second_factor_and_replay(auth: Auth) -> None:
    target = await staff(auth, "target@staff.example", Role.MODERATOR)
    admin = await staff(auth, "admin@staff.example", Role.ADMINISTRATOR)
    await enroll(admin)
    path = f"/api/v1/admin/users/{target.user_id}/second-factor"
    problem(await admin.send("DELETE", path), 404, "second_factor_not_found")

    with time_machine.travel(START + STEP, tick=False):
        await enroll(target)
    key = str(uuid4())
    assert (await admin.send("DELETE", path, key=key)).status_code == 204
    replay = await admin.send("DELETE", path, key=key)
    assert replay.status_code == 204
    assert replay.headers["Idempotent-Replayed"] == "true"
    await auth.db.rollback()
    records = await auth.db.scalar(
        select(func.count()).where(AuditRecord.action == "identity.second_factor.reset")
    )
    assert records == 1


# Secrets stay out of logs; building blocks


@pytest.mark.usefixtures("frozen")
async def test_secret_and_codes_are_not_logged(
    auth: Auth, capsys: pytest.CaptureFixture[str]
) -> None:
    configure_logging(auth.settings, process="api")
    panel = await staff(auth, "admin@staff.example", Role.ADMINISTRATOR)
    secret, codes = await enroll(panel)
    problem(await verify(panel, codes[0][:6] + "zz"), 400, "second_factor_code_invalid")
    logs = capsys.readouterr().out
    assert logs
    for sensitive in (secret, *codes, totp(secret)):
        assert sensitive not in logs


def test_match_totp_window_and_used_steps() -> None:
    secret = pyotp.random_base32()
    totp_ = pyotp.TOTP(secret)
    now = START
    step = totp_.timecode(now)
    assert match_totp(secret, totp_.at(now), now, 1, None) == step
    assert match_totp(secret, totp_.at(now - STEP), now, 1, None) == step - 1
    assert match_totp(secret, totp_.at(now + STEP), now, 1, None) == step + 1
    assert match_totp(secret, totp_.at(now - 2 * STEP), now, 1, None) is None
    assert match_totp(secret, totp_.at(now), now, 1, step) is None
    assert match_totp(secret, totp_.at(now), now, 0, step - 1) == step


def test_keyring_binds_values_to_rows_and_rotates() -> None:
    old, new = b"o" * 32, b"n" * 32
    sealed = Keyring([old]).seal(b"secret", b"row-1")
    rotated = Keyring([new, old])
    assert rotated.open(sealed, b"row-1") == b"secret"
    assert rotated.seal(b"secret", b"row-1")[:8] != sealed[:8]
    with pytest.raises(SealedValueUnreadableError):
        rotated.open(sealed, b"row-2")
    with pytest.raises(SealedValueUnreadableError):
        Keyring([new]).open(sealed, b"row-1")
    with pytest.raises(ValueError, match="at least one key"):
        Keyring([])


def test_second_factor_settings() -> None:
    settings = Settings()
    assert settings.panel_session_ttl == timedelta(hours=12)
    assert settings.panel_session_idle_timeout == timedelta(minutes=30)
    assert settings.second_factor_recovery_codes == 10
    assert settings.second_factor_max_attempts == 5
    assert settings.second_factor_lockout == timedelta(minutes=15)
    with pytest.raises(ValueError, match="32 bytes"):
        Settings(second_factor_encryption_keys=[SecretStr("c2hvcnQ=")])
