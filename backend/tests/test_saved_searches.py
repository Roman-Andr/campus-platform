"""Saved feed queries, ownership and publication summaries on PostgreSQL."""

import asyncio
from datetime import timedelta
from typing import Any
from uuid import uuid4

import pytest
import time_machine
from httpx2 import Response
from sqlalchemy.ext.asyncio import AsyncEngine

from campus.core import clock
from campus.core.db import create_session_factory
from campus.modules.identity import Role
from campus.modules.listings.saved_searches import check_saved_searches
from campus.modules.notifications import SAVED_SEARCH_MATCHES
from tests.affiliation_helpers import confirm_areas
from tests.test_feed import grant
from tests.test_identity import Auth
from tests.test_listings import auth, borrower, owner, places, publish, request, staff
from tests.test_notification_settings import patch_settings
from tests.test_notifications import drain, feed, realtime
from tests.test_profile import Account, Places

__all__ = ["auth", "borrower", "owner", "places", "realtime", "staff"]

ROOT = "/api/v1/saved-searches"


async def call(
    account: Account,
    method: str,
    path: str = "",
    body: dict[str, Any] | None = None,
    *,
    key: str | None = None,
) -> Response:
    return await account.auth.client.request(
        method,
        ROOT + path,
        headers={**account.headers, "Idempotency-Key": key or str(uuid4())},
        json=body,
    )


async def save(account: Account, **filters: Any) -> dict[str, Any]:
    response = await call(
        account, "POST", body={"name": "  Bikes  ", "filters": filters}
    )
    assert response.status_code == 201, response.text
    result: dict[str, Any] = response.json()
    return result


@pytest.mark.parametrize(
    "role", [None, Role.MODERATOR, Role.ADMINISTRATOR, Role.HEADMAN]
)
async def test_crud_is_owner_scoped(
    owner: Account, borrower: Account, staff: Account, places: Places, role: Role | None
) -> None:
    if role is Role.HEADMAN:
        await confirm_areas(borrower)
        await grant(borrower, role, dormitory_id=places.dubki)
    elif role is not None:
        await grant(borrower, role)
    search = await save(owner, q="bikes", kind="giveaway", catalog="items")
    assert search["name"] == "Bikes"
    path = f"/{search['id']}"
    for other in (borrower, staff):
        assert (await call(other, "GET")).json() == {"items": []}
        assert (await call(other, "GET", path)).status_code == 404
        assert (await call(other, "PATCH", path, {"name": "Other"})).status_code == 404
        assert (await call(other, "DELETE", path)).status_code == 404
    assert (await call(owner, "GET")).json() == {"items": [search]}
    assert (await call(owner, "GET", path)).json() == search
    renamed = await call(owner, "PATCH", path, {"name": "Campus bikes"})
    assert renamed.json() == {**search, "name": "Campus bikes"}
    assert (await call(owner, "DELETE", path)).status_code == 204
    assert (await call(owner, "GET", path)).status_code == 404


async def test_anonymous_and_idempotent_concurrent_limit(
    auth: Auth, owner: Account
) -> None:
    auth.app.state.settings = auth.settings.model_copy(update={"saved_search_limit": 1})
    body = {"name": "Bikes", "filters": {"q": "bikes"}}
    for method, path in (
        ("POST", ""),
        ("GET", ""),
        ("GET", f"/{uuid4()}"),
        ("PATCH", f"/{uuid4()}"),
        ("DELETE", f"/{uuid4()}"),
    ):
        anonymous = await auth.client.request(
            method, ROOT + path, json=body, headers={"Idempotency-Key": str(uuid4())}
        )
        assert anonymous.status_code == 401
    missing = await auth.client.post(ROOT, json=body, headers=owner.headers)
    assert missing.json()["code"] == "idempotency_key_missing"
    keys = [str(uuid4()), str(uuid4())]
    responses = await asyncio.gather(
        *(call(owner, "POST", body=body, key=key) for key in keys)
    )
    assert sorted(response.status_code for response in responses) == [201, 409]
    index = next(
        i for i, response in enumerate(responses) if response.status_code == 201
    )
    limited = responses[1 - index]
    assert limited.headers["content-type"].startswith("application/problem+json")
    assert limited.json()["code"] == "saved_search_limit"
    same = await call(owner, "POST", body=body, key=keys[index])
    assert same.json() == responses[index].json()
    changed = await call(owner, "POST", body={**body, "name": "New"}, key=keys[index])
    assert changed.status_code == 422
    assert changed.json()["code"] == "idempotency_key_reused"
    assert len((await call(owner, "GET")).json()["items"]) == 1


@pytest.fixture
def long_lived_access(auth: Auth) -> None:
    auth.settings = auth.settings.model_copy(
        update={"access_token_ttl": timedelta(days=1)}
    )
    auth.app.state.settings = auth.settings


@pytest.mark.usefixtures("long_lived_access", "realtime")
async def test_summaries_use_publication_windows_and_feed_visibility(
    owner: Account,
    borrower: Account,
    staff: Account,
    engine: AsyncEngine,
    places: Places,
) -> None:
    auth = owner.auth
    sessions = create_session_factory(engine)
    with time_machine.travel(clock.now(), tick=False) as time:
        old = await publish(owner, title="City bike", audience="community")
        draft = await publish(owner, title="Draft bike", draft=True)
        time.shift(timedelta(seconds=1))
        matching = await save(
            borrower,
            area="city",
            catalog="items",
            kind="giveaway",
            category_id=old["category_id"],
            dormitory_id=str(places.dubki),
            q="bikes",
        )
        await save(staff, q="велосипеды")  # All matching publications are student-only.
        await save(borrower, q="bikes", area="dormitory")  # Includes no city listings.
        await save(borrower, q="bikes", kind="loan")
        time.shift(timedelta(seconds=1))
        await confirm_areas(owner)
        await publish(owner, title="Отдам велосипед")
        await publish(owner, title="City bike")
        await publish(owner, title="Desk")
        await publish(owner, title="Closed bike", visibility="dormitory")
        assert (
            await request(owner, "POST", f"/{draft['id']}/publish")
        ).status_code == 200
        await check_saved_searches(sessions, auth.settings)
        await drain(engine, auth)
        assert not await summaries(borrower)

        time.shift(auth.settings.saved_search_interval)
        await asyncio.gather(
            check_saved_searches(sessions, auth.settings),
            check_saved_searches(sessions, auth.settings),
        )
        await drain(engine, auth)
        notices = await summaries(borrower)
        assert [item["params"]["saved_search_id"] for item in notices] == [
            matching["id"]
        ]
        assert notices[0]["text"]
        assert not await summaries(staff)
        await check_saved_searches(sessions, auth.settings)
        time.shift(auth.settings.saved_search_interval)
        await check_saved_searches(sessions, auth.settings)
        await drain(engine, auth)
        assert await summaries(borrower) == notices


@pytest.mark.usefixtures("long_lived_access", "realtime")
async def test_opt_out_before_scan_and_before_inbox_delivery(
    owner: Account, borrower: Account, staff: Account, engine: AsyncEngine
) -> None:
    settings = owner.auth.settings
    sessions = create_session_factory(engine)
    with time_machine.travel(clock.now(), tick=False) as time:
        await save(borrower, q="bike")
        await save(staff, q="bike")
        off = {"types": {SAVED_SEARCH_MATCHES: False}}
        assert (await patch_settings(borrower, off)).status_code == 200
        time.shift(timedelta(seconds=1))
        await publish(owner, title="A bike", audience="community")
        time.shift(settings.saved_search_interval)
        await check_saved_searches(sessions, settings)
        assert (await patch_settings(staff, off)).status_code == 200
        await drain(engine, owner.auth)
        assert not await summaries(borrower)
        assert not await summaries(staff)
        assert (
            await patch_settings(borrower, {"types": {SAVED_SEARCH_MATCHES: True}})
        ).status_code == 200
        time.shift(settings.saved_search_interval)
        await check_saved_searches(sessions, settings)
        await drain(engine, owner.auth)
        assert not await summaries(borrower)


async def summaries(account: Account) -> list[dict[str, Any]]:
    return [
        item
        for item in (await feed(account))["items"]
        if item["type"] == SAVED_SEARCH_MATCHES
    ]
