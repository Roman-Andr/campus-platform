"""Club catalog visibility, search, pagination and scheduler races on PostgreSQL."""

import asyncio
from datetime import UTC, datetime, timedelta
from urllib.parse import parse_qs, urlencode, urlsplit
from uuid import UUID

import httpx2
import time_machine
from pydantic import SecretStr

from campus.core import clock
from campus.modules.communities.catalog import keyboard_terms, mark_inactive_clubs
from campus.modules.files import File
from campus.modules.identity import Role
from campus.modules.publications import Page
from tests.test_community_pages import PAGES, PANEL, member, post
from tests.test_complaints import call, configure
from tests.test_disputes import administrator, grant, moderator, new_student
from tests.test_identity import Auth
from tests.test_listings import auth, borrower, owner, places, staff
from tests.test_profile import Account, Places
from tests.test_qr import user_id

__all__ = ["administrator", "auth", "borrower", "moderator", "owner", "places", "staff"]

CATALOG = f"{PAGES}/clubs"
SUGGESTIONS = f"{CATALOG}/suggestions"


async def create(account: Account, name: str, description: str = "") -> str:
    response = await call(
        account, "POST", CATALOG, {"name": name, "description": description}
    )
    assert response.status_code == 201, response.text
    return str(response.json()["id"])


async def get(account: Account, path: str = CATALOG, **params: str) -> httpx2.Response:
    return await call(account, "GET", f"{path}?{urlencode(params)}")


def ids(response: httpx2.Response) -> list[str]:
    assert response.status_code == 200, response.text
    return [item["id"] for item in response.json()["items"]]


def test_keyboard_terms_include_both_layouts() -> None:
    assert "роботы" in keyboard_terms("HJ,JNS")
    assert "campus" in keyboard_terms("СФЬЗГЫ")


async def test_bilingual_search_typos_and_cursor(
    owner: Account, borrower: Account
) -> None:
    first = await create(owner, "Robotics Lab", "Building robots and exploring planets")
    second = await create(owner, "Астрономия", "Наблюдаем за далёкими галактиками")
    third = await create(owner, "Art")
    await post(owner, first)
    await post(owner, second)
    assert ids(await get(owner, q="lab ROBOTCS")) == [first]
    assert ids(await get(owner, q="planets")) == [first]
    assert ids(await get(owner, q="галактика")) == [second]
    assert ids(await get(owner, q="галактиками")) == [second]
    assert ids(await get(owner, q="explorign planets")) == [first]

    page = await get(owner, size="1")
    assert ids(page) == [second]
    assert page.json()["items"][0]["publication_count"] == 1
    first_cursor = page.json()["next_page"]
    page = await get(owner, size="1", cursor=first_cursor)
    assert ids(page) == [first]
    page = await get(owner, size="1", cursor=page.json()["next_page"])
    assert ids(page) == [third]
    assert page.json()["items"][0]["last_published_at"] is None
    assert page.json()["next_page"] is None
    name_order = ids(await get(owner, order_by="name"))
    assert set(name_order) == {first, second, third}
    assert name_order.index(third) < name_order.index(first)
    for response in (
        await get(owner, cursor=first_cursor, order_by="name"),
        await get(owner, cursor=first_cursor, q="Art"),
        await get(borrower, cursor=first_cursor),
    ):
        assert response.status_code == 400
        assert response.headers["content-type"].startswith("application/problem+json")


async def test_list_and_catalog_keep_covers_and_subscriptions_with_their_pages(
    owner: Account, borrower: Account
) -> None:
    configure(
        owner.auth,
        s3_endpoint_url="https://objects.example.test",
        s3_access_key=SecretStr("test-object-access"),
        s3_secret_key=SecretStr("test-object-secret"),
    )
    with_cover = await create(owner, "With a cover")
    unready = await create(owner, "Cover not ready")
    empty = await create(owner, "No cover")
    expires = clock.now() + timedelta(hours=1)
    async with owner.auth.app.state.session_factory.begin() as session:
        ready = File(
            owner_id=user_id(owner),
            page_id=UUID(with_cover),
            status="ready",
            key="club-cover/ready",
            upload_expires_at=expires,
            expires_at=expires,
        )
        session.add_all(
            [
                ready,
                File(
                    owner_id=user_id(owner),
                    page_id=UUID(unready),
                    status="processing",
                    key="club-cover/unready",
                    upload_expires_at=expires,
                    expires_at=expires,
                ),
            ]
        )
        await session.flush()
        cover_id = str(ready.id)

    for account, page in (
        (owner, with_cover),
        (borrower, with_cover),
        (owner, unready),
    ):
        assert (
            await call(account, "PUT", f"{PAGES}/{page}/subscription")
        ).status_code == 204

    pages = await get(borrower, PAGES)
    assert set(ids(pages)) == {with_cover, unready, empty}
    assert {
        item["id"]: (item["subscriber_count"], item["subscribed"])
        for item in pages.json()["items"]
    } == {with_cover: (2, True), unready: (1, False), empty: (0, False)}

    catalog = await get(borrower)
    assert set(ids(catalog)) == {with_cover, unready, empty}
    for response in (pages, catalog):
        covers = {item["id"]: item["cover"] for item in response.json()["items"]}
        assert covers[unready] is None
        assert covers[empty] is None
        assert covers[with_cover]["id"] == cover_id
        for field, name in (("url", "photo"), ("preview_url", "preview")):
            url = urlsplit(covers[with_cover][field])
            assert url.path.endswith(f"/club-cover/ready/{name}")
            assert parse_qs(url.query)["X-Amz-Expires"] == [
                str(int(owner.auth.settings.photo_read_ttl.total_seconds()))
            ]

    details = await call(borrower, "GET", f"{PAGES}/{with_cover}")
    assert details.status_code == 200, details.text
    assert details.json()["cover"]["id"] == cover_id
    assert (details.json()["subscriber_count"], details.json()["subscribed"]) == (
        2,
        True,
    )

    assert ids(await get(borrower, PAGES, after=max(with_cover, unready, empty))) == []


async def test_suggestions_allow_creation_and_use_threshold(owner: Account) -> None:
    match = await create(owner, "РОБОТЫ Кампуса")
    assert ids(await get(owner, SUGGESTIONS, name="кампуса рОбоТы")) == [match]
    assert ids(await get(owner, SUGGESTIONS, name="Робты Кампуса")) == [match]
    assert ids(await get(owner, SUGGESTIONS, name="hj,jns rfvgecf")) == [match]
    configure(owner.auth, club_similarity_threshold=0.95, club_suggestion_limit=1)
    assert ids(await get(owner, SUGGESTIONS, name="Робты Кампуса")) == []
    duplicate = await create(owner, "РОБОТЫ Кампуса")
    assert duplicate != match
    assert len(ids(await get(owner, SUGGESTIONS, name="кампуса роботы"))) == 1


async def test_catalog_and_suggestion_access(  # noqa: PLR0913, PLR0917 - role fixtures
    owner: Account,
    borrower: Account,
    staff: Account,
    moderator: Account,
    administrator: Account,
    places: Places,
) -> None:
    auth = owner.auth
    club = await create(owner, "Robotics")
    assert await member(owner, club, borrower, "editors") == 204
    headman = await new_student(auth, places, 142)
    await grant(headman, Role.HEADMAN, places)
    outsider = await new_student(auth, places, 143)
    incomplete = Account(auth, await auth.login(email="incomplete@university.example"))
    for path in (CATALOG, f"{SUGGESTIONS}?name=Robotics"):
        assert (await auth.client.get(path)).status_code == 401

    for account in (
        owner,
        borrower,
        headman,
        outsider,
        staff,
        moderator,
        administrator,
        incomplete,
    ):
        assert ids(await get(account)) == [club]
    for account in (owner, borrower, headman, outsider):
        assert ids(await get(account, SUGGESTIONS, name="Robotics")) == [club]
    for account in (incomplete, staff, moderator, administrator):
        result = await get(account, SUGGESTIONS, name="Robotics")
        assert result.status_code == 403, result.text
        assert result.headers["content-type"].startswith("application/problem+json")

    async with auth.app.state.session_factory.begin() as session:
        row = await session.get_one(Page, UUID(club))
        row.inactive = True
    for account in (owner, borrower):
        assert ids(await get(account)) == []
        assert ids(await get(account, q="Robotics")) == [club]
        assert ids(await get(account, SUGGESTIONS, name="Robotics")) == [club]
    for account in (headman, outsider, staff, moderator, administrator):
        assert ids(await get(account, q="Robotics")) == []
        assert (await call(account, "GET", f"{PAGES}/{club}")).status_code == 200
    assert ids(await get(outsider, SUGGESTIONS, name="Robotics")) == []
    assert ids(await get(moderator, PANEL, inactive="true")) == [club]
    assert ids(await get(administrator, PANEL, inactive="false")) == []
    assert (await get(staff, PANEL, inactive="true")).status_code == 403


async def test_inactivity_boundary_frozen_visibility_and_reactivation(
    auth: Auth, places: Places
) -> None:
    configure(auth, access_token_ttl=timedelta(days=365))
    start = datetime(2026, 8, 31, 15, tzinfo=UTC)
    cutoff = datetime(2027, 2, 28, 15, tzinfo=UTC)
    with time_machine.travel(start, tick=False):
        editor = await new_student(auth, places, 144)
        never_posted = await create(editor, "Never posted")
        dormant = await create(editor, "Dormant")
        await post(editor, dormant)
    with time_machine.travel(cutoff - timedelta(seconds=1), tick=False):
        async with auth.app.state.session_factory.begin() as session:
            assert await mark_inactive_clubs(session, auth.settings) == 0
        assert set(ids(await get(editor))) == {never_posted, dormant}
    with time_machine.travel(cutoff, tick=False):
        frozen = await create(editor, "Frozen")
        async with auth.app.state.session_factory.begin() as session:
            page = await session.get_one(Page, UUID(frozen))
            page.owner_id = None
            page.frozen = True
            assert await mark_inactive_clubs(session, auth.settings) == 2
        assert ids(await get(editor)) == [frozen]
        page = (await get(editor)).json()["items"][0]
        assert page["frozen"] is True
        assert (await call(editor, "GET", f"{PAGES}/{never_posted}")).json()["inactive"]
        assert (
            await call(editor, "POST", f"{PAGES}/{dormant}/posts", {"body": ""})
        ).status_code == 409
        assert ids(await get(editor)) == [frozen]
        await post(editor, dormant)
        assert ids(await get(editor)) == [dormant, frozen]
        assert (await get(editor)).json()["items"][0]["publication_count"] == 2

        async def sweep() -> None:
            async with auth.app.state.session_factory.begin() as session:
                await mark_inactive_clubs(session, auth.settings)

        async with auth.app.state.session_factory.begin() as session:
            stale = await session.get_one(Page, UUID(never_posted))
            stale.inactive = False
        await asyncio.gather(sweep(), post(editor, never_posted))
        assert set(ids(await get(editor))) == {never_posted, dormant, frozen}
