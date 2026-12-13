"""Ordinary page comment scope and replay regressions on synthetic PostgreSQL."""

from uuid import uuid4

from tests.test_chat_blocklist import block
from tests.test_community_pages import PAGES, club, post
from tests.test_complaints import call
from tests.test_listings import auth, borrower, owner, places
from tests.test_personal_pages import personal
from tests.test_profile import Account

__all__ = ["auth", "borrower", "owner", "places"]


def _thread(page: str, post_id: str) -> str:
    return f"{PAGES}/{page}/posts/{post_id}/comments"


async def test_page_comment_idempotency_and_exact_thread(
    owner: Account, borrower: Account
) -> None:
    page = await club(owner)
    separate = await club(owner)
    article = (await post(owner, page))["id"]
    sibling = (await post(owner, page))["id"]
    thread = _thread(page, article)
    body = {"body": "Root synthetic comment"}
    key = str(uuid4())

    missing = await borrower.auth.client.post(
        thread, json=body, headers=borrower.headers
    )
    assert missing.status_code == 400, missing.text

    created = await call(borrower, "POST", thread, body, key=key)
    assert created.status_code == 201, created.text
    root = created.json()
    repeated = await call(borrower, "POST", thread, body, key=key)
    assert repeated.status_code == 201, repeated.text
    assert repeated.json()["id"] == root["id"]

    reply_body = {"body": "Child synthetic comment", "parent_id": root["id"]}
    other = await call(borrower, "POST", _thread(page, sibling), reply_body)
    assert other.status_code == 404, other.text
    for method, payload in [("GET", None), ("POST", body)]:
        wrong = await call(borrower, method, _thread(separate, article), payload)
        assert wrong.status_code == 404, wrong.text

    reply = await call(borrower, "POST", thread, reply_body)
    assert reply.status_code == 201, reply.text
    assert reply.json()["parent_id"] == root["id"]
    assert reply.json()["quote"] == root["body"]
    grandson = await call(
        borrower, "POST", thread, {"body": "Too deep", "parent_id": reply.json()["id"]}
    )
    assert grandson.status_code == 409, grandson.text

    listed = await call(borrower, "GET", thread)
    assert listed.status_code == 200, listed.text
    assert listed.headers["cache-control"] == "private, no-store"
    assert [item["id"] for item in listed.json()["items"]] == [
        root["id"],
        reply.json()["id"],
    ]


async def test_personal_comment_policy_and_replay_after_access_loss(
    owner: Account, borrower: Account
) -> None:
    page = await personal(owner)
    article = (await post(owner, page))["id"]
    thread = _thread(page, article)
    subscription = f"{PAGES}/{page}/subscription"
    changed = await call(
        owner, "PUT", f"{PAGES}/{page}/comments", {"policy": "subscribers"}
    )
    assert changed.status_code == 204, changed.text
    private_text = "Synthetic text visible only in this accessible thread"
    body = {"body": private_text}
    not_subscribed = await call(borrower, "POST", thread, body)
    assert not_subscribed.status_code == 403, not_subscribed.text
    empty = await call(borrower, "GET", thread)
    assert empty.status_code == 200, empty.text
    assert empty.json()["items"] == []

    assert (await call(borrower, "PUT", subscription)).status_code == 204
    key = str(uuid4())
    created = await call(borrower, "POST", thread, body, key=key)
    assert created.status_code == 201, created.text
    assert (await call(borrower, "DELETE", subscription)).status_code == 204

    still_visible = await call(borrower, "GET", thread)
    assert still_visible.status_code == 200, still_visible.text
    assert [row["id"] for row in still_visible.json()["items"]] == [
        created.json()["id"]
    ]
    denied_new = await call(
        borrower, "POST", thread, {"body": "Policy denies a new write"}
    )
    assert denied_new.status_code == 403, denied_new.text

    assert (await block(owner, borrower)).status_code == 201
    for response in (
        await call(borrower, "GET", thread),
        await call(borrower, "POST", thread, body, key=key),
    ):
        assert response.status_code == 404, response.text
        assert private_text not in response.text


async def test_replayed_reply_never_returns_old_parent_quote(
    owner: Account, borrower: Account
) -> None:
    page = await club(owner)
    article = (await post(owner, page))["id"]
    thread = _thread(page, article)
    old = "Synthetic original parent wording"
    new = "Synthetic updated parent wording"
    parent = await call(owner, "POST", thread, {"body": old})
    assert parent.status_code == 201, parent.text
    parent_id = parent.json()["id"]
    body = {"body": "Synthetic reply", "parent_id": parent_id}
    key = str(uuid4())
    child = await call(borrower, "POST", thread, body, key=key)
    assert child.status_code == 201, child.text
    assert child.json()["quote"] == old

    edit = await call(owner, "PUT", f"{thread}/{parent_id}", {"body": new})
    assert edit.status_code == 200, edit.text
    fresh = await call(borrower, "GET", thread)
    assert fresh.status_code == 200, fresh.text
    assert fresh.json()["items"][1]["quote"] == new
    replay = await call(borrower, "POST", thread, body, key=key)
    assert replay.status_code == 409, replay.text
    assert old not in replay.text
    after = await call(borrower, "GET", thread)
    assert after.status_code == 200, after.text
    assert [row["id"] for row in after.json()["items"]] == [
        parent_id,
        child.json()["id"],
    ]


async def test_bounded_read_closed_post_and_deleted_parent(
    owner: Account, borrower: Account
) -> None:
    page = await club(owner)
    article = (await post(owner, page))["id"]
    thread = _thread(page, article)
    created = await call(owner, "POST", thread, {"body": "Synthetic parent"})
    assert created.status_code == 201, created.text
    parent_id = created.json()["id"]
    reply = await call(
        borrower, "POST", thread, {"body": "Synthetic child", "parent_id": parent_id}
    )
    assert reply.status_code == 201, reply.text

    page_one = await call(borrower, "GET", f"{thread}?limit=1")
    assert page_one.status_code == 200, page_one.text
    first = page_one.json()
    assert first["can_comment"]
    assert first["items"][0]["id"] == parent_id
    assert first["next_offset"] == 1
    page_two = await call(borrower, "GET", f"{thread}?limit=1&offset=1")
    assert page_two.status_code == 200, page_two.text
    assert page_two.json()["items"][0]["id"] == reply.json()["id"]
    assert page_two.json()["next_offset"] is None

    closed = await call(owner, "PUT", f"{thread}?closed=true")
    assert closed.status_code == 204, closed.text
    denied = await call(borrower, "POST", thread, {"body": "Closed post"})
    assert denied.status_code == 409, denied.text
    forbidden = await call(borrower, "DELETE", f"{thread}/{parent_id}")
    assert forbidden.status_code == 403, forbidden.text

    key = str(uuid4())
    removed = await call(owner, "DELETE", f"{thread}/{parent_id}", key=key)
    assert removed.status_code == 204, removed.text
    repeated = await call(owner, "DELETE", f"{thread}/{parent_id}", key=key)
    assert repeated.status_code == 204, repeated.text

    visible = await call(borrower, "GET", thread)
    assert visible.status_code == 200, visible.text
    view = visible.json()
    assert not view["can_comment"]
    tombstone, child = view["items"]
    assert tombstone["id"] == parent_id
    assert tombstone["body"] is None
    assert tombstone["author_id"] is None
    assert child["quote"] is None
    assert "Synthetic parent" not in visible.text
