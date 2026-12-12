"""Pinned publication permissions, visibility and stable filtered feed pages."""

import asyncio
import base64
import json
from datetime import datetime, timedelta
from typing import Any
from uuid import UUID, uuid4

import pytest
import time_machine
from httpx2 import Response
from sqlalchemy import event, select, update
from sqlalchemy.engine import ExecutionContext
from sqlalchemy.sql.compiler import Compiled

from campus.core import clock
from campus.core.audit import AuditRecord
from campus.core.db import create_engine, create_session_factory
from campus.modules.identity import Role, RoleAssignment, User
from campus.modules.listings import Item
from campus.modules.publications import Publication
from tests.affiliation_helpers import confirm_areas
from tests.panel import open_panel
from tests.test_listings import borrower, owner, publish, request, reserve
from tests.test_profile import Account, Places, auth, places
from tests.test_second_factor import sign_in

__all__ = ["auth", "borrower", "owner", "places"]
PANEL_PUBLICATIONS = "/api/v1/admin/publications"


@pytest.mark.parametrize("suffix", ["", "?q=desk", "?q=стол"])
async def test_concurrent_feed_reuses_compiled_sql(
    owner: Account, borrower: Account, suffix: str
) -> None:
    listing = await publish(owner, title="Desk Стол")
    app = owner.auth.app
    original = app.state.session_factory
    settings = owner.auth.settings.model_copy(
        update={
            "database_pool_size": 2,
            "database_max_overflow": 0,
            "database_pool_timeout": 2,
        }
    )
    engine = create_engine(settings)
    compiled: list[Compiled | None] = []

    def track(*, statement: str, context: ExecutionContext, **_kwargs: Any) -> None:
        if "FROM listing " in statement and "LIMIT" in statement:
            compiled.append(context.compiled)

    event.listen(engine.sync_engine, "before_cursor_execute", track, named=True)
    app.state.session_factory = create_session_factory(engine)
    try:
        async with asyncio.timeout(10):
            responses = await asyncio.gather(
                *(request(borrower, "GET", suffix) for _ in range(12))
            )
    finally:
        app.state.session_factory = original
        await engine.dispose()
    assert all(response.status_code == 200 for response in responses)
    assert all(
        response.json()["items"][0]["id"] == listing["id"] for response in responses
    )
    assert len(compiled) == len(responses)
    assert compiled[0] is not None
    assert all(query is compiled[0] for query in compiled)


async def grant(account: Account, role: Role, **scope: Any) -> None:
    account.auth.db.add(
        RoleAssignment(
            user_id=UUID(account.tokens["user"]["id"]),
            role=role,
            **scope,
        )
    )
    await account.auth.db.commit()


def content(**overrides: Any) -> dict[str, Any]:
    return {
        "title": "Campus notice",
        "description": "Information only",
        "visibility": "city",
        "pinned_until": (clock.now() + timedelta(seconds=10)).isoformat(),
        **overrides,
    }


async def notice(account: Account, **overrides: Any) -> dict[str, Any]:
    response = await request(account, "POST", "/publications", content(**overrides))
    assert response.status_code == 201, response.text
    result: dict[str, Any] = response.json()
    return result


async def panel_publication(
    account: Account,
    method: str,
    suffix: str = "",
    data: dict[str, Any] | None = None,
    key: str | None = None,
) -> Response:
    return await account.auth.client.request(
        method,
        PANEL_PUBLICATIONS + suffix,
        json=data,
        headers={
            **account.headers,
            "Idempotency-Key": key or str(uuid4()),
            "X-Client-Platform": "admin",
        },
    )


@pytest.mark.parametrize(
    ("account_type", "role"),
    [
        ("student", None),
        ("employee", None),
        ("alumni", None),
        ("student", Role.HEADMAN),
        ("student", Role.MODERATOR),
    ],
)
async def test_panel_publication_role_matrix(
    owner: Account, places: Places, account_type: str, role: Role | None
) -> None:
    if role is Role.HEADMAN:
        await confirm_areas(owner)
        await grant(owner, role, dormitory_id=places.dubki)
    elif role:
        await grant(owner, role)
    await owner.auth.db.execute(
        update(User)
        .where(User.id == UUID(owner.tokens["user"]["id"]))
        .values(account_type=account_type)
    )
    await owner.auth.db.commit()
    await open_panel(owner.auth.db, owner.tokens)
    suffix = f"/{uuid4()}"
    for method, path, data in [
        ("GET", "", None),
        ("GET", suffix, None),
        ("POST", "", content(city_id=str(places.moscow))),
        ("PATCH", suffix, {"title": "Changed", "description": "Notice", "version": 1}),
    ]:
        response = await panel_publication(owner, method, path, data)
        assert response.status_code == 403, response.text


async def test_panel_publication_rejects_mobile_and_unverified_sessions(
    owner: Account,
) -> None:
    await grant(owner, Role.ADMINISTRATOR)
    response = await panel_publication(owner, "GET")
    assert response.status_code == 403
    assert response.json()["code"] == "panel_session_required"
    unverified = await sign_in(owner.auth, "unverified@university.example")
    account = Account(owner.auth, unverified.tokens)
    await grant(account, Role.ADMINISTRATOR)
    response = await panel_publication(account, "GET")
    assert response.status_code == 403
    assert response.json()["code"] == "second_factor_required"


async def test_panel_validates_publication_input(
    owner: Account, places: Places
) -> None:
    await grant(owner, Role.ADMINISTRATOR)
    await open_panel(owner.auth.db, owner.tokens)
    payload = content(city_id=str(places.perm))
    for bad in [
        {**payload, "visibility": "dormitory"},
        {**payload, "audience": "students"},
        {**payload, "city_id": str(uuid4())},
        {**payload, "pinned_until": clock.now().isoformat()},
        {key: value for key, value in payload.items() if key != "pinned_until"},
    ]:
        invalid = await panel_publication(owner, "POST", data=bad)
        assert invalid.status_code == 422, invalid.text
        assert invalid.headers["content-type"] == "application/problem+json"


async def test_panel_publication_workflow(
    owner: Account, borrower: Account, places: Places
) -> None:
    await confirm_areas(owner)
    await grant(owner, Role.HEADMAN, dormitory_id=places.dubki)
    local = await notice(owner, visibility="dormitory", dormitory_id=str(places.dubki))
    regular = await publish(owner)
    # The administrator can work from the panel before completing a student profile.
    admin = Account(
        owner.auth, await owner.auth.login(email="admin@university.example")
    )
    for account in (admin, owner):
        await grant(account, Role.ADMINISTRATOR)
        await open_panel(account.auth.db, account.tokens)

    with time_machine.travel(clock.now(), tick=False) as traveller:
        payload = content(city_id=str(places.perm))
        key = str(uuid4())
        created = await panel_publication(admin, "POST", data=payload, key=key)
        duplicate = await panel_publication(admin, "POST", data=payload, key=key)
        assert created.status_code == duplicate.status_code == 201, created.text
        city_pin = created.json()
        assert duplicate.json() == city_pin
        assert city_pin["city_id"] == str(places.perm)
        assert city_pin["city_timezone"] == "Asia/Yekaterinburg"
        suffix = f"/{city_pin['id']}"
        other_data = {**payload, "visibility": "university"}
        university = await panel_publication(admin, "POST", data=other_data)
        assert university.status_code == 201, university.text
        university_pin = university.json()
        assert (await reserve(borrower, university_pin)).status_code == 409
        assert (await request(borrower, "GET", suffix)).status_code == 404
        first = (await panel_publication(admin, "GET", "?size=1")).json()
        second = (
            await panel_publication(
                admin, "GET", f"?size=1&cursor={first['next_page']}"
            )
        ).json()
        assert {item["id"] for item in first["items"] + second["items"]} == {
            city_pin["id"],
            university_pin["id"],
        }
        assert second["next_page"] is None

        changed = {"title": "Updated", "description": "Notice", "version": 1}
        for outside in (local, regular):
            path = f"/{outside['id']}"
            assert (await panel_publication(admin, "GET", path)).status_code == 404
            assert (
                await panel_publication(admin, "PATCH", path, changed)
            ).status_code == 404
        assert (await panel_publication(admin, "GET", suffix)).json() == city_pin
        results = await asyncio.gather(
            panel_publication(admin, "PATCH", suffix, changed),
            panel_publication(
                owner, "PATCH", suffix, {**changed, "title": "Concurrent"}
            ),
        )
        winner, conflict = sorted(results, key=lambda result: result.status_code)
        assert winner.status_code == 200, winner.text
        assert conflict.status_code == 409
        assert conflict.json()["code"] == "listing_version_conflict"
        assert conflict.json()["current_version"] == 2
        assert (await panel_publication(admin, "GET", suffix)).json() == winner.json()

        traveller.shift(timedelta(seconds=11))
        assert (await panel_publication(admin, "GET", suffix)).status_code == 200
        updated = await panel_publication(
            admin, "PATCH", suffix, {**changed, "version": 2}
        )
        assert updated.status_code == 200, updated.text
        assert updated.json()["pinned_until"] == city_pin["pinned_until"]
        assert await owner.auth.db.get(Publication, UUID(city_pin["id"])) is not None
        assert await owner.auth.db.get(Item, UUID(city_pin["id"])) is None
        actions = await owner.auth.db.scalars(
            select(AuditRecord.action).where(
                AuditRecord.object_id == UUID(city_pin["id"])
            )
        )
        assert sorted(actions) == [
            "administration.publication.edit",
            "administration.publication.edit",
            "administration.publication.publish",
        ]


@pytest.mark.parametrize(
    ("account_type", "role"),
    [
        ("student", None),
        ("employee", None),
        ("alumni", None),
        ("student", Role.MODERATOR),
    ],
)
async def test_denied_publish_roles(
    owner: Account, account_type: str, role: Role | None
) -> None:
    if role:
        await grant(owner, role)
    await owner.auth.db.execute(
        update(User)
        .where(User.id == UUID(owner.tokens["user"]["id"]))
        .values(account_type=account_type)
    )
    await owner.auth.db.commit()
    for scope in ("city", "university", "faculty", "dormitory"):
        response = await request(
            owner, "POST", "/publications", content(visibility=scope)
        )
        assert response.status_code == 403, response.text


@pytest.mark.parametrize("scope", ["faculty", "dormitory"])
async def test_headman_scope(owner: Account, places: Places, scope: str) -> None:
    await confirm_areas(owner)
    own = places.dubki if scope == "dormitory" else places.economics
    other = places.perm_dormitory if scope == "dormitory" else places.perm_faculty
    await grant(owner, Role.HEADMAN, **{f"{scope}_id": own})
    await notice(owner, visibility=scope, **{f"{scope}_id": str(own)})
    for data in [
        content(visibility=scope, **{f"{scope}_id": str(other)}),
        content(visibility="city"),
        content(visibility="university"),
        content(visibility="faculty" if scope == "dormitory" else "dormitory"),
    ]:
        assert (await request(owner, "POST", "/publications", data)).status_code == 403


@pytest.mark.parametrize("scope", ["city", "university"])
async def test_administrator_publish(
    owner: Account, places: Places, scope: str
) -> None:
    await grant(owner, Role.ADMINISTRATOR)
    listing = await notice(owner, visibility=scope, city_id=str(places.perm))
    assert listing["city_id"] == str(places.perm)
    assert (
        await request(
            owner,
            "POST",
            "/publications",
            content(visibility="dormitory", dormitory_id=str(places.dubki)),
        )
    ).status_code == 403


async def test_pins_visibility_expiry_and_interactions(
    owner: Account,
    borrower: Account,
    places: Places,
) -> None:
    await confirm_areas(owner)
    await confirm_areas(borrower)
    await grant(owner, Role.HEADMAN, dormitory_id=places.dubki)
    outsider = Account(
        owner.auth, await owner.auth.login(email="foreign@university.example")
    )
    assert (
        await outsider.put(
            {
                "city_id": str(places.perm),
                "faculty_id": str(places.perm_faculty),
                "dormitory_id": str(places.perm_dormitory),
                "course": 2,
            }
        )
    ).status_code == 200
    await confirm_areas(outsider)
    await grant(outsider, Role.HEADMAN, dormitory_id=places.perm_dormitory)
    await grant(owner, Role.ADMINISTRATOR)
    with time_machine.travel(clock.now(), tick=False) as traveller:
        pin = await notice(
            owner, visibility="dormitory", dormitory_id=str(places.dubki)
        )
        foreign = await notice(
            outsider, visibility="dormitory", dormitory_id=str(places.perm_dormitory)
        )
        university = await notice(
            owner, visibility="university", city_id=str(places.perm)
        )
        traveller.shift(timedelta(seconds=1))
        ordinary = await publish(owner)
        items = (await request(borrower, "GET")).json()["items"]
        assert [i["id"] for i in items] == [university["id"], pin["id"], ordinary["id"]]
        assert foreign["id"] not in [i["id"] for i in items]
        assert (await request(borrower, "GET", f"/{foreign['id']}")).status_code == 404
        assert (
            await request(borrower, "GET", f"/{university['id']}")
        ).status_code == 200
        assert (await reserve(borrower, pin)).status_code == 409
        traveller.shift(timedelta(seconds=10))
        items = (await request(borrower, "GET")).json()["items"]
        assert [i["id"] for i in items] == [ordinary["id"], university["id"], pin["id"]]


@pytest.mark.parametrize("admin", [False, True])
async def test_edit_unpin_and_cancel(
    owner: Account,
    borrower: Account,
    places: Places,
    admin: bool,
) -> None:
    await confirm_areas(owner)
    await grant(owner, Role.HEADMAN, dormitory_id=places.dubki)
    pin = await notice(owner, visibility="dormitory", dormitory_id=str(places.dubki))
    for path, data in [
        (f"/{pin['id']}", {"title": "Changed", "description": "Notice", "version": 1}),
        (f"/{pin['id']}/unpin", None),
        (f"/{pin['id']}/cancel", None),
    ]:
        assert (
            await request(borrower, "PATCH" if data else "POST", path, data)
        ).status_code == 403
    if admin:
        await grant(borrower, Role.ADMINISTRATOR)
    actor = borrower if admin else owner
    edited = await request(
        actor,
        "PATCH",
        f"/{pin['id']}",
        {
            "title": "Changed",
            "description": "Notice",
            "version": 1,
        },
    )
    assert edited.status_code == 200, edited.text
    stale = await request(
        actor,
        "PATCH",
        f"/{pin['id']}",
        {
            "title": "Stale",
            "description": "Notice",
            "version": 1,
        },
    )
    assert stale.status_code == 409
    unpinned = await request(actor, "POST", f"/{pin['id']}/unpin")
    assert unpinned.status_code == 200
    assert unpinned.json()["pinned_until"] is None
    assert pin["id"] in [i["id"] for i in (await request(owner, "GET")).json()["items"]]
    assert (await request(actor, "POST", f"/{pin['id']}/cancel")).status_code == 200
    assert (await request(owner, "GET")).json()["items"] == []


async def test_filters_and_snapshot_pages(owner: Account, places: Places) -> None:
    await grant(owner, Role.ADMINISTRATOR)
    with time_machine.travel(clock.now(), tick=False) as traveller:
        pin = await notice(owner)
        expected = [pin["id"]]
        for n in range(4):
            traveller.shift(timedelta(seconds=1))
            item = await publish(owner, title=f"Item {n}")
            expected.insert(1, item["id"])
        category = item["category_id"]
        for suffix in [
            "kind=giveaway",
            f"category_id={category}",
            f"dormitory_id={places.dubki}",
            f"kind=giveaway&category_id={category}&dormitory_id={places.dubki}",
        ]:
            items = (await request(owner, "GET", "?" + suffix)).json()["items"]
            assert len(items) == (5 if suffix.startswith("dormitory") else 4)
        assert (
            await request(owner, "GET", f"?dormitory_id={places.perm_dormitory}")
        ).json()["items"] == []
        first = (await request(owner, "GET", "?size=2")).json()
        cursor = first["next_page"]
        seen = [i["id"] for i in first["items"]]
        traveller.shift(timedelta(minutes=2))
        await publish(owner, title="Inserted during scrolling")
        assert (
            await request(owner, "GET", f"?size=2&kind=giveaway&cursor={cursor}")
        ).status_code == 400
        while cursor:
            response = await request(owner, "GET", f"?size=2&cursor={cursor}")
            assert response.status_code == 200, response.text
            result = response.json()
            seen += [i["id"] for i in result["items"]]
            cursor = result["next_page"]
        assert seen == expected


def feed_cursor_parts(cursor: str) -> list[Any]:
    raw = base64.urlsafe_b64decode(cursor + "=" * (-len(cursor) % 4))
    parts: list[Any] = json.loads(raw)
    return parts


async def test_forged_feed_snapshot_is_rejected(owner: Account) -> None:
    with time_machine.travel(clock.now(), tick=False) as traveller:
        for n in range(2):
            traveller.shift(timedelta(seconds=1))
            await publish(owner, title=f"Item {n}")
        first = (await request(owner, "GET", "?size=1")).json()
        assert first["next_page"] is not None
        snapshot, cursor, mac = feed_cursor_parts(first["next_page"])
        # Edit the snapshot time, keeping the rest: the attacker has no key.
        forged = base64.urlsafe_b64encode(
            json.dumps(
                [
                    (
                        datetime.fromisoformat(snapshot) - timedelta(seconds=1)
                    ).isoformat(),
                    cursor,
                    mac,
                ]
            ).encode()
        )
        response = await request(
            owner, "GET", f"?size=1&cursor={forged.decode().rstrip('=')}"
        )
    assert response.status_code == 400
    assert response.json()["code"] == "invalid_cursor"


async def test_expired_feed_snapshot_is_rejected(owner: Account) -> None:
    ttl = timedelta(seconds=2)
    owner.auth.settings = owner.auth.settings.model_copy(
        update={"feed_snapshot_ttl": ttl}
    )
    owner.auth.app.state.settings = owner.auth.settings
    with time_machine.travel(clock.now(), tick=False) as traveller:
        for n in range(2):
            traveller.shift(timedelta(seconds=1))
            await publish(owner, title=f"Item {n}")
        cursor = (await request(owner, "GET", "?size=1")).json()["next_page"]
        assert cursor is not None
        # Still within the configured snapshot lifetime.
        traveller.shift(ttl - timedelta(seconds=1))
        assert (
            await request(owner, "GET", f"?size=1&cursor={cursor}")
        ).status_code == 200
        # Now the snapshot is older than CAMPUS_FEED_SNAPSHOT_TTL.
        traveller.shift(timedelta(seconds=2))
        response = await request(owner, "GET", f"?size=1&cursor={cursor}")
    assert response.status_code == 400
    assert response.json()["code"] == "invalid_cursor"


@pytest.mark.parametrize(
    "overrides",
    [
        {"pinned_until": "2020-01-01T00:00:00Z"},
        {"title": " "},
        {"description": " "},
    ],
)
async def test_invalid_publication(owner: Account, overrides: dict[str, Any]) -> None:
    await grant(owner, Role.ADMINISTRATOR)
    response = await request(owner, "POST", "/publications", content(**overrides))
    assert response.status_code == 422


async def test_publication_mutations_replay(owner: Account) -> None:
    await grant(owner, Role.ADMINISTRATOR)
    payload = content()
    create_key = str(uuid4())
    first = await request(owner, "POST", "/publications", payload, key=create_key)
    replay = await request(owner, "POST", "/publications", payload, key=create_key)
    assert replay.status_code == first.status_code == 201
    assert replay.json() == first.json()
    listing = first.json()
    assert await owner.auth.db.get(Publication, UUID(listing["id"])) is not None
    assert await owner.auth.db.get(Item, UUID(listing["id"])) is None
    for method, suffix, data in [
        (
            "PATCH",
            "",
            {
                "title": "Updated",
                "description": "Notice",
                "version": 1,
                "pinned_until": (clock.now() + timedelta(days=1)).isoformat(),
            },
        ),
        ("POST", "/unpin", None),
        ("POST", "/cancel", None),
    ]:
        key = str(uuid4())
        first = await request(owner, method, f"/{listing['id']}{suffix}", data, key=key)
        replay = await request(
            owner, method, f"/{listing['id']}{suffix}", data, key=key
        )
        assert first.status_code == replay.status_code == 200, first.text
        assert first.json() == replay.json()


async def test_filter_combinations_and_scope(
    owner: Account,
    borrower: Account,
    places: Places,
) -> None:
    await confirm_areas(owner)
    await confirm_areas(borrower)
    categories = (await request(owner, "GET", "/categories")).json()["items"]
    wanted, other = categories[0]["id"], categories[1]["id"]
    city = await publish(owner, category_id=wanted)
    faculty = await publish(owner, category_id=wanted, visibility="faculty")
    await publish(owner, category_id=other)
    await grant(owner, Role.ADMINISTRATOR)
    await notice(owner)
    for area in ("city", "faculty"):
        expected = [faculty["id"], city["id"]] if area == "city" else [faculty["id"]]
        response = await request(
            owner,
            "GET",
            f"?area={area}&kind=giveaway&category_id={wanted}&dormitory_id={places.dubki}",
        )
        assert [i["id"] for i in response.json()["items"]] == expected
    # Filter metadata is a snapshot, independent of subsequent profile moves.
    await owner.auth.db.execute(
        update(User)
        .where(User.id == UUID(owner.tokens["user"]["id"]))
        .values(dormitory_id=None)
    )
    await owner.auth.db.commit()
    response = await request(
        borrower,
        "GET",
        f"?kind=giveaway&category_id={wanted}&dormitory_id={places.dubki}",
    )
    assert {i["id"] for i in response.json()["items"]} == {city["id"], faculty["id"]}


async def test_university_publication_favorite_survives_pin_expiry(
    owner: Account,
    borrower: Account,
    places: Places,
) -> None:
    await grant(owner, Role.ADMINISTRATOR)
    with time_machine.travel(clock.now(), tick=False) as traveller:
        publication = await notice(
            owner, visibility="university", city_id=str(places.perm)
        )
        publication_id = publication["id"]
        assert (
            await request(borrower, "PUT", f"/{publication_id}/favorite")
        ).status_code == 204
        traveller.shift(timedelta(seconds=1))
        ordinary = await publish(owner)
        assert (
            await request(borrower, "PUT", f"/{ordinary['id']}/favorite")
        ).status_code == 204
        first = (await request(borrower, "GET", "?size=1")).json()
        assert first["items"][0]["id"] == publication_id
        assert first["items"][0]["favorite"] is True
        traveller.shift(timedelta(minutes=1))
        second = (
            await request(borrower, "GET", "?size=1&cursor=" + first["next_page"])
        ).json()
        assert second["items"][0]["id"] == ordinary["id"]
        assert second["items"][0]["favorite"] is True
        items = (await request(borrower, "GET", "/favorites")).json()["items"]
        favorite = next(item for item in items if item["listing_id"] == publication_id)
        assert favorite["available"] is True
        assert favorite["listing"]["favorite"] is True
        assert favorite["listing"]["expires_at"] is None
        assert favorite["listing"]["visibility"] == "university"
        fresh = (await request(borrower, "GET")).json()["items"]
        assert [item["id"] for item in fresh] == [ordinary["id"], publication_id]
        assert all(item["favorite"] for item in fresh)
        assert all(
            not item["favorite"]
            for item in (await request(owner, "GET")).json()["items"]
        )
        assert (
            await request(owner, "POST", f"/{publication_id}/cancel")
        ).status_code == 200
        items = (await request(borrower, "GET", "/favorites")).json()["items"]
        favorite = next(item for item in items if item["listing_id"] == publication_id)
        assert favorite["available"] is False
        assert "listing" not in favorite
