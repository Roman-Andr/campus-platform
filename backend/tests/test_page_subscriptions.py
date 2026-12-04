"""Page subscription permissions, persistence and worker delivery."""

import asyncio
from datetime import UTC, datetime
from typing import Any
from uuid import UUID, uuid4

import pytest
from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncEngine

from campus.modules.identity import Affiliation, Role, User
from campus.modules.notifications import PAGE_PUBLISHED, Notification
from campus.modules.publications import is_page_subscriber
from tests.affiliation_helpers import confirm_areas
from tests.test_community_pages import PAGES, PANEL, POST, club, post
from tests.test_complaints import call
from tests.test_disputes import administrator, grant, moderator, new_student
from tests.test_listings import auth, borrower, owner, places, staff
from tests.test_notification_settings import external, get_settings, patch_settings
from tests.test_notifications import drain, feed, realtime
from tests.test_profile import Account, Places
from tests.test_qr import user_id

__all__ = [
    "administrator",
    "auth",
    "borrower",
    "external",
    "moderator",
    "owner",
    "places",
    "realtime",
    "staff",
]

SUBSCRIPTIONS = f"{PAGES}/subscriptions"


async def test_concurrent_subscription_and_cursor(
    owner: Account, borrower: Account
) -> None:
    page = await club(owner)
    path = f"{PAGES}/{page}/subscription"
    missing = await borrower.auth.client.put(path, headers=borrower.headers)
    assert missing.status_code == 400
    assert missing.headers["content-type"].startswith("application/problem+json")
    assert (await call(borrower, "DELETE", path)).status_code == 204

    results = await asyncio.gather(
        call(borrower, "PUT", path), call(borrower, "PUT", path)
    )
    assert [result.status_code for result in results] == [204, 204]
    for account, subscribed in ((owner, False), (borrower, True)):
        result = (await call(account, "GET", f"{PAGES}/{page}")).json()
        assert result["subscriber_count"] == 1
        assert result["subscribed"] is subscribed
    assert await is_page_subscriber(borrower.auth.db, UUID(page), user_id(borrower))

    other = await club(owner)
    assert (
        await call(borrower, "PUT", f"{PAGES}/{other}/subscription")
    ).status_code == 204
    first = (await call(borrower, "GET", f"{SUBSCRIPTIONS}?size=1")).json()
    assert len(first["items"]) == 1
    cursor = first["next_page"]
    assert cursor
    second = (
        await call(borrower, "GET", f"{SUBSCRIPTIONS}?size=1&cursor={cursor}")
    ).json()
    assert second["next_page"] is None
    assert {row["id"] for row in [*first["items"], *second["items"]]} == {page, other}
    assert (await call(owner, "GET", SUBSCRIPTIONS)).json()["items"] == []
    assert (
        await call(owner, "GET", f"{SUBSCRIPTIONS}?cursor={cursor}")
    ).status_code == 400
    for _ in range(2):
        assert (await call(borrower, "DELETE", path)).status_code == 204
    assert (await call(borrower, "GET", f"{PAGES}/{page}")).json()[
        "subscriber_count"
    ] == 0


async def test_subscription_role_matrix(  # noqa: PLR0913, PLR0917 - role fixtures
    owner: Account,
    borrower: Account,
    staff: Account,
    moderator: Account,
    administrator: Account,
    places: Places,
) -> None:
    page = await club(owner)
    path = f"{PAGES}/{page}/subscription"
    await grant(owner, Role.HEADMAN, places)
    for account in (borrower, staff, owner, moderator, administrator):
        assert (await call(account, "PUT", path)).status_code == 204
    for account_type in ("alumni", "former_employee"):
        await owner.auth.db.execute(
            update(User)
            .where(User.id == user_id(borrower))
            .values(account_type=account_type)
        )
        await owner.auth.db.commit()
        denied = await call(borrower, "PUT", path)
        assert denied.status_code == 403
        assert denied.json()["code"] == "forbidden"


@pytest.mark.parametrize("kind", ["dormitory", "faculty"])
async def test_closed_page_subscription_and_lost_access(  # noqa: PLR0913, PLR0917 - role fixtures
    owner: Account,
    borrower: Account,
    moderator: Account,
    administrator: Account,
    places: Places,
    kind: str,
    engine: AsyncEngine,
    realtime: list[tuple[UUID, dict[str, Any], UUID]],
) -> None:
    area_id = places.dubki if kind == "dormitory" else places.economics
    created = await call(
        administrator,
        "POST",
        f"{PANEL}/areas",
        {"name": "Community notices", "kind": kind, "area_id": str(area_id)},
    )
    assert created.status_code == 201, created.text
    page = created.json()["id"]
    path = f"{PAGES}/{page}/subscription"
    await confirm_areas(owner)
    assert (await call(owner, "PUT", path)).status_code == 204
    for outsider in (borrower, moderator):
        assert (await call(outsider, "PUT", path)).status_code == 403
        assert (await call(outsider, "GET", f"{PAGES}/{page}/posts")).status_code == 403
    assert (await call(administrator, "PUT", path)).status_code == 204
    assert (await call(owner, "GET", f"{PAGES}/{page}/posts")).status_code == 200
    await post(administrator, page)
    await owner.auth.db.execute(
        update(Affiliation)
        .where(Affiliation.user_id == user_id(owner), Affiliation.kind == kind)
        .values(state="revoked", revocation_reason="test")
    )
    await owner.auth.db.commit()
    await drain(engine, owner.auth)
    assert not realtime
    assert all(item["type"] != PAGE_PUBLISHED for item in (await feed(owner))["items"])
    assert (await call(owner, "GET", SUBSCRIPTIONS)).json()["items"] == []
    assert (await call(owner, "DELETE", path)).status_code == 204


@pytest.mark.time_machine(datetime(2026, 12, 3, 20, 30, tzinfo=UTC))
async def test_worker_notifies_only_eligible_subscribers(  # noqa: PLR0913, PLR0917 - role fixtures
    owner: Account,
    borrower: Account,
    moderator: Account,
    staff: Account,
    places: Places,
    engine: AsyncEngine,
    external: list[UUID],
    realtime: list[tuple[UUID, dict[str, Any], UUID]],
) -> None:
    page = await club(owner)
    path = f"{PAGES}/{page}/subscription"
    for follower in (owner, borrower, moderator, staff):
        assert (await call(follower, "PUT", path)).status_code == 204
    assert (await get_settings(moderator))["types"][PAGE_PUBLISHED] is True
    assert (
        await patch_settings(
            moderator,
            {"types": {PAGE_PUBLISHED: False}, "quiet_hours": {"enabled": False}},
        )
    ).status_code == 200
    assert (
        await patch_settings(staff, {"quiet_hours": {"enabled": False}})
    ).status_code == 200
    late = await new_student(owner.auth, places, 42)

    key = str(uuid4())
    publication = await call(owner, "POST", f"{PAGES}/{page}/posts", POST, key=key)
    replay = await call(owner, "POST", f"{PAGES}/{page}/posts", POST, key=key)
    assert publication.status_code == replay.status_code == 201
    item = publication.json()
    assert replay.json()["id"] == item["id"]
    assert (
        await owner.auth.db.scalar(
            select(func.count())
            .select_from(Notification)
            .where(Notification.type == PAGE_PUBLISHED)
        )
        == 0
    )
    assert (await call(late, "PUT", path)).status_code == 204
    await drain(engine, owner.auth)
    for follower in (borrower, moderator, staff):
        delivered = [
            notice
            for notice in (await feed(follower))["items"]
            if notice["type"] == PAGE_PUBLISHED
        ]
        assert len(delivered) == 1
        assert delivered[0]["params"] == {"page_id": page, "post_id": item["id"]}
    for account in (owner, late):
        assert all(
            notice["type"] != PAGE_PUBLISHED
            for notice in (await feed(account))["items"]
        )
    assert len(external) == 1
    assert {entry[0] for entry in realtime} == {
        user_id(borrower),
        user_id(moderator),
        user_id(staff),
    }
