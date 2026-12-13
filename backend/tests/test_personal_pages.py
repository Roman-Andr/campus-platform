"""Personal pages share the publication and subscription lifecycle."""

import asyncio
from datetime import timedelta
from uuid import UUID, uuid4

import pytest
import time_machine
from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncEngine

from campus.core import clock
from campus.modules.communities.media import purge_publications
from campus.modules.communities.subscriptions import can_comment_on_page
from campus.modules.identity import PermissionContext, User
from campus.modules.notifications import PAGE_PUBLISHED
from campus.modules.publications import Page, PostStatus, Publication
from tests.test_account_deletion import run_deletion
from tests.test_chat_blocklist import block, unblock
from tests.test_community_pages import PAGES, PANEL, POST, post
from tests.test_complaints import call, complain, reason
from tests.test_disputes import administrator, moderator
from tests.test_listings import auth, borrower, owner, places
from tests.test_notification_settings import external
from tests.test_notifications import drain, feed, realtime
from tests.test_page_polls import options, post_path, publish, subscribe
from tests.test_photos import ready, rustfs, storage
from tests.test_profile import Account
from tests.test_public_profile import view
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
    "reason",
    "rustfs",
    "storage",
]


async def personal(owner: Account) -> str:
    path = f"{PAGES}/personal/{user_id(owner)}"
    result = await call(owner, "PUT", path)
    assert result.status_code == 200, result.text
    return str(result.json()["id"])


async def test_first_open_and_ownership(
    owner: Account,
    borrower: Account,
    administrator: Account,
    moderator: Account,
) -> None:
    db = owner.auth.db
    path = f"{PAGES}/personal/{user_id(owner)}"
    assert (await view(borrower, owner)).status_code == 200
    assert (
        await db.scalar(select(Page.id).where(Page.owner_id == user_id(owner))) is None
    )
    a, b = await asyncio.gather(call(owner, "PUT", path), call(borrower, "PUT", path))
    assert a.json()["id"] == b.json()["id"]
    page = a.json()["id"]
    base = f"{PAGES}/{page}"
    assert (await call(owner, "GET", base + "/posts")).json()["items"] == []
    assert not (await call(owner, "GET", PAGES)).json()["items"]
    assert (await call(owner, "DELETE", base)).status_code == 404
    await subscribe(borrower, page)
    await db.execute(
        update(User).where(User.id == user_id(owner)).values(first_name="New")
    )
    await db.commit()
    item = await post(owner, page)
    assert item["page_name"].startswith("New ")
    assert (await call(borrower, "GET", PAGES + "/subscriptions")).json()["items"] == [
        {"id": page, "name": item["page_name"]}
    ]
    url = post_path(page, item)
    for viewer in (borrower, moderator, administrator):
        assert (await call(viewer, "POST", base + "/posts", POST)).status_code == 403
        assert (await call(viewer, "PUT", url, POST)).status_code == 403
        assert (await call(viewer, "DELETE", url)).status_code == 403
        assert (
            await call(viewer, "PUT", base + "/comments", {"policy": "nobody"})
        ).status_code == 403
    await db.execute(
        update(User).where(User.id == user_id(owner)).values(account_type="alumni")
    )
    await db.commit()
    assert not (await call(owner, "GET", base + "/posts")).json()["items"][0][
        "can_edit"
    ]
    assert (await call(owner, "DELETE", url)).status_code == 403
    requested = await call(owner, "POST", "/api/v1/me/account-deletion")
    assert requested.status_code == 200, requested.text
    with time_machine.travel(
        clock.now() + owner.auth.settings.account_deletion_delay + timedelta(minutes=1),
        tick=False,
    ):
        assert await run_deletion(owner.auth) == 1
    assert (await call(borrower, "GET", base)).status_code == 404
    assert (
        await db.scalar(
            select(Publication.status).where(Publication.id == UUID(item["id"]))
        )
        == PostStatus.DELETED
    )


async def test_comments(owner: Account, borrower: Account) -> None:
    page = await personal(owner)
    item = await publish(owner, page)
    db = owner.auth.db

    async def allowed(kind: str = "student") -> bool:
        return await can_comment_on_page(
            db,
            await db.get_one(Page, UUID(page), populate_existing=True),
            await db.get_one(Publication, UUID(item["id"]), populate_existing=True),
            PermissionContext(user_id(borrower), kind, ()),
        )

    assert await allowed()
    assert not await allowed("alumni")
    path = f"{PAGES}/{page}/comments"
    assert (
        await call(owner, "PUT", path, {"policy": "subscribers"})
    ).status_code == 204
    assert not await allowed()
    await subscribe(borrower, page)
    assert await allowed()
    url = post_path(page, item)
    assert (
        await call(borrower, "PUT", url + "/vote", {"option_ids": [options(item)[0]]})
    ).status_code == 204
    for closed in ("true", "false"):
        assert (
            await call(owner, "PUT", url + "/comments?closed=" + closed)
        ).status_code == 204
        assert await allowed() == (closed == "false")
    assert (await call(owner, "PUT", path, {"policy": "nobody"})).status_code == 204
    assert not await allowed()


@pytest.mark.parametrize("reverse", [True, False])
async def test_open_replay_respects_current_block(
    owner: Account, borrower: Account, reverse: bool
) -> None:
    path = f"{PAGES}/personal/{user_id(owner)}"
    key = str(uuid4())
    original = await call(borrower, "PUT", path, key=key)
    assert original.status_code == 200, original.text
    replay = await call(borrower, "PUT", path, key=key)
    assert replay.headers["Idempotent-Replayed"] == "true"
    assert replay.json() == original.json()

    left, right = (owner, borrower) if reverse else (borrower, owner)
    assert (await block(left, right)).is_success
    denied = await call(borrower, "PUT", path, key=key)
    assert denied.status_code == 404
    assert "Idempotent-Replayed" not in denied.headers
    assert original.json()["id"] not in denied.text
    assert (await unblock(left, right)).is_success

    replay = await call(borrower, "PUT", path, key=key)
    assert replay.status_code == 200
    assert replay.headers["Idempotent-Replayed"] == "true"
    assert replay.json() == original.json()


async def test_open_replay_respects_owner_anonymization(
    owner: Account, borrower: Account
) -> None:
    requested = await call(owner, "POST", "/api/v1/me/account-deletion")
    assert requested.status_code == 200, requested.text
    path = f"{PAGES}/personal/{user_id(owner)}"
    key = str(uuid4())
    original = await call(borrower, "PUT", path, key=key)
    assert original.status_code == 200, original.text
    # Make the real worker run within the borrower's idempotency window.
    db = owner.auth.db
    await db.execute(
        update(User)
        .where(User.id == user_id(owner))
        .values(deletion_due_at=clock.now())
    )
    await db.commit()
    assert await run_deletion(owner.auth) == 1
    denied = await call(borrower, "PUT", path, key=key)
    assert denied.status_code == 404
    assert "Idempotent-Replayed" not in denied.headers
    assert original.json()["id"] not in denied.text


@pytest.mark.parametrize("reverse", [True, False])
@pytest.mark.usefixtures("external", "realtime")
async def test_block(
    owner: Account, borrower: Account, reverse: bool, engine: AsyncEngine, reason: str
) -> None:
    page = await personal(owner)
    await subscribe(borrower, page)
    item = await publish(owner, page)
    url = post_path(page, item)
    first = options(item)[0]
    base = f"{PAGES}/{page}"
    left, right = (owner, borrower) if reverse else (borrower, owner)
    assert (await block(left, right)).is_success
    for path in (base, base + "/posts", url + f"/options/{first}/voters"):
        assert (await call(borrower, "GET", path)).status_code == 404
    assert (await call(borrower, "PUT", base + "/subscription")).status_code == 404
    assert (
        await call(borrower, "PUT", url + "/vote", {"option_ids": [first]})
    ).status_code == 404
    assert (
        await complain(borrower, "publication", item["id"], reason)
    ).status_code == 404
    await drain(engine, owner.auth)
    assert not any(
        row["type"] == PAGE_PUBLISHED for row in (await feed(borrower))["items"]
    )
    assert (await unblock(left, right)).is_success
    assert (
        await call(borrower, "PUT", url + "/vote", {"option_ids": [first]})
    ).status_code == 204
    await post(owner, page)
    await drain(engine, owner.auth)
    assert any(row["type"] == PAGE_PUBLISHED for row in (await feed(borrower))["items"])


@pytest.mark.usefixtures("storage")
async def test_photo_lifecycle(
    owner: Account, borrower: Account, moderator: Account, reason: str
) -> None:
    page = await personal(owner)
    path = f"{PAGES}/{page}/posts"
    photo = await ready(owner)
    for ids in ([], [await ready(borrower)]):
        assert (
            await call(owner, "POST", path, {"body": "", "photo_ids": ids})
        ).status_code == 409
    created = await call(owner, "POST", path, {"body": "", "photo_ids": [photo]})
    assert created.status_code == 201, created.text
    item = created.json()
    assert item["photos"][0]["url"]
    url = post_path(page, item)
    assert (
        await call(owner, "PUT", url, {"body": "Caption", "photo_ids": [photo]})
    ).status_code == 200
    assert (
        await complain(borrower, "publication", item["id"], reason)
    ).status_code == 201
    evidence = await call(moderator, "GET", f"{PANEL}/posts/{item['id']}/evidence")
    assert evidence.json()["versions"][0]["photos"][0]["id"] == photo
    assert (await block(owner, borrower)).is_success
    assert (await call(borrower, "GET", path)).status_code == 404
    assert (await call(owner, "DELETE", url)).status_code == 204
    settings = owner.auth.settings
    with time_machine.travel(
        clock.now() + settings.publication_retention + timedelta(minutes=1), tick=False
    ):
        async with owner.auth.app.state.session_factory.begin() as db:
            assert await purge_publications(db, settings) == 1
