from datetime import timedelta
from uuid import UUID

from sqlalchemy import update

from campus.core import clock
from campus.core.web.pagination import Page, PageParams
from campus.modules.identity import User
from campus.modules.listings.models import Listing
from campus.modules.publications import Publication
from campus.modules.subscription_feed.cursor import TimelineFilter
from campus.modules.subscription_feed.timeline import TimelineItem, read_timeline
from tests.affiliation_helpers import confirm_areas
from tests.test_chat_blocklist import block, unblock
from tests.test_community_pages import PAGES, PANEL, club, post
from tests.test_complaints import call
from tests.test_disputes import administrator
from tests.test_listings import auth, borrower, owner, places, publish
from tests.test_personal_pages import personal
from tests.test_profile import Account, Places, moscow_profile
from tests.test_qr import user_id

__all__ = ["administrator", "auth", "borrower", "owner", "places"]


async def test_mixed_timeline_revalidates_follow_and_preserves_order(
    owner: Account, borrower: Account
) -> None:
    page = await club(owner)
    other_page = await club(owner)
    subscription = f"{PAGES}/{page}/subscription"
    assert (await call(borrower, "PUT", subscription)).status_code == 204
    visible = await post(owner, page)
    await post(owner, other_page)
    listing = await publish(owner, title="Mixed feed listing", description="x" * 320)
    listing_id = UUID(listing["id"])
    post_id = UUID(visible["id"])
    db = borrower.auth.db
    # Equal server timestamps force the same stable tie-break across sources.
    common_time = clock.now() - timedelta(seconds=1)
    await db.execute(
        update(Listing).where(Listing.id == listing_id).values(created_at=common_time)
    )
    await db.execute(
        update(Publication)
        .where(Publication.id == post_id)
        .values(created_at=common_time)
    )
    await db.commit()

    async def feed(
        mode: TimelineFilter, size: int, cursor: str | None = None
    ) -> Page[TimelineItem]:
        viewer = await db.get_one(User, user_id(borrower))
        return await read_timeline(
            db, viewer, mode, PageParams(size, cursor), settings=borrower.auth.settings
        )

    full = await feed(TimelineFilter.ALL, 20)
    assert [item.id for item in full.items] == sorted(
        [listing_id, post_id], reverse=True
    )
    assert [item.created_at for item in full.items] == sorted(
        (item.created_at for item in full.items), reverse=True
    )
    assert (await feed(TimelineFilter.LISTINGS, 10)).items[0].excerpt == "x" * 280
    only_pages = await feed(TimelineFilter.PAGES, 10)
    assert [(item.id, item.page_id) for item in only_pages.items] == [
        (post_id, UUID(page))
    ]
    first = await feed(TimelineFilter.ALL, 1)
    assert first.next_page is not None
    second = await feed(TimelineFilter.ALL, 1, first.next_page)
    assert [item.id for item in first.items + second.items] == [
        item.id for item in full.items
    ]
    assert second.next_page is None
    path = "/api/v1/subscription-feed"
    visible_target = await call(borrower, "GET", f"{path}/post/{post_id}")
    assert visible_target.status_code == 200, visible_target.text
    assert visible_target.headers["cache-control"] == "private, no-store"
    assert visible_target.json()["page_id"] == page
    assert (await call(owner, "GET", f"{path}/post/{post_id}")).status_code == 404
    assert (await call(borrower, "GET", f"{path}/poll/{post_id}")).status_code == 404
    response = await call(borrower, "GET", f"{path}?size=1")
    assert response.status_code == 200, response.text
    api_next = response.json()["next_page"]
    assert api_next
    assert (await call(owner, "GET", f"{path}?cursor={api_next}")).status_code == 400
    assert (
        await call(borrower, "GET", f"{path}?mode=pages&cursor={api_next}")
    ).status_code == 400
    assert (await call(borrower, "DELETE", subscription)).status_code == 204
    assert (await call(borrower, "GET", f"{path}/post/{post_id}")).status_code == 404
    after_unfollow = await feed(TimelineFilter.ALL, 20)
    assert [item.id for item in after_unfollow.items] == [listing_id]
    assert all(
        item.id != post_id
        for item in (await feed(TimelineFilter.ALL, 10, first.next_page)).items
    )


async def test_personal_card_uses_current_name_and_bilateral_block(
    owner: Account, borrower: Account
) -> None:
    page = await personal(owner)
    path = "/api/v1/subscription-feed"
    assert (
        await call(borrower, "PUT", f"{PAGES}/{page}/subscription")
    ).status_code == 204
    publication = await post(owner, page)
    target = f"{path}/post/{publication['id']}"
    db = owner.auth.db
    await db.execute(
        update(User)
        .where(User.id == user_id(owner))
        .values(first_name="Updated", last_name="Synthetic")
    )
    await db.commit()
    for endpoint, items in ((f"{path}?mode=pages", True), (target, False)):
        response = await call(borrower, "GET", endpoint)
        assert response.status_code == 200, response.text
        row = response.json()["items"][0] if items else response.json()
        assert row["title"] == "Updated Synthetic"
    for actor, other in ((owner, borrower), (borrower, owner)):
        result = await block(actor, other)
        assert result.is_success, result.text
        assert (await call(borrower, "GET", target)).status_code == 404
        assert (await call(borrower, "GET", f"{path}?mode=pages")).json()["items"] == []
        assert (await unblock(actor, other)).is_success


async def test_lost_dormitory_excludes_continuation_and_exact_card(
    administrator: Account, owner: Account, borrower: Account, places: Places
) -> None:
    await confirm_areas(borrower)
    created = await call(
        administrator,
        "POST",
        f"{PANEL}/areas",
        {
            "name": "Synthetic dorm notices",
            "kind": "dormitory",
            "area_id": str(places.dubki),
        },
    )
    assert created.status_code == 201, created.text
    page = created.json()["id"]
    assert (
        await call(borrower, "PUT", f"{PAGES}/{page}/subscription")
    ).status_code == 204
    protected = (await post(administrator, page))["id"]
    newest = (await publish(owner, title="Newer public listing"))["id"]
    retained = (await publish(owner, title="Older public listing"))["id"]

    now = clock.now()
    db = borrower.auth.db
    for item, age in ((newest, 1), (retained, 3)):
        await db.execute(
            update(Listing)
            .where(Listing.id == UUID(item))
            .values(created_at=now - timedelta(seconds=age))
        )
    await db.execute(
        update(Publication)
        .where(Publication.id == UUID(protected))
        .values(created_at=now - timedelta(seconds=2))
    )
    await db.commit()

    path = "/api/v1/subscription-feed"
    target = f"{path}/post/{protected}"
    first = await call(borrower, "GET", f"{path}?size=1")
    assert first.status_code == 200, first.text
    assert [row["id"] for row in first.json()["items"]] == [newest]
    next_page = first.json()["next_page"]
    assert next_page
    tail = f"{path}?size=2&cursor={next_page}"
    before = await call(borrower, "GET", tail)
    assert before.status_code == 200, before.text
    assert [row["id"] for row in before.json()["items"]] == [protected, retained]
    assert (await call(borrower, "GET", target)).status_code == 200

    changed = await borrower.put(moscow_profile(places, dormitory_id=None))
    assert changed.status_code == 200, changed.text
    after = await call(borrower, "GET", tail)
    assert after.status_code == 200, after.text
    assert [row["id"] for row in after.json()["items"]] == [retained]
    assert (await call(borrower, "GET", target)).status_code == 404
