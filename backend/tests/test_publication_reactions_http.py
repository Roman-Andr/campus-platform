"""Publication reactions through independently scoped ordinary HTTP routes."""

from uuid import uuid4

from sqlalchemy import delete, update

from campus.modules.identity import Affiliation, AreaKind, User
from tests.affiliation_helpers import confirm_areas
from tests.test_chat_blocklist import block
from tests.test_community_pages import PAGES, club, post
from tests.test_complaints import call
from tests.test_disputes import administrator
from tests.test_forum import FORUM, PANEL, topic
from tests.test_listings import auth, borrower, owner, places
from tests.test_personal_pages import personal
from tests.test_profile import Account, Places
from tests.test_qr import user_id

__all__ = ["administrator", "auth", "borrower", "owner", "places"]


async def test_personal_counts_replay_and_current_scope(
    owner: Account, borrower: Account
) -> None:
    page_id = await personal(owner)
    other_page = await club(owner)
    post_id = (await post(owner, page_id))["id"]
    path = f"{PAGES}/{page_id}/posts/{post_id}"
    wrong = f"{PAGES}/{other_page}/posts/{post_id}"
    assert (await call(borrower, "GET", f"{wrong}/reactions")).status_code == 404
    assert (
        await call(borrower, "PUT", f"{wrong}/reaction", {"kind": "like"})
    ).status_code == 404
    key = str(uuid4())
    added = await call(borrower, "PUT", f"{path}/reaction", {"kind": "like"}, key=key)
    assert added.status_code == 204, added.text
    changed = await call(borrower, "PUT", f"{path}/reaction", {"kind": "love"})
    assert changed.status_code == 204, changed.text
    replay = await call(borrower, "PUT", f"{path}/reaction", {"kind": "like"}, key=key)
    assert replay.status_code == 204, replay.text
    mine = await call(borrower, "GET", f"{path}/reactions")
    assert mine.status_code == 200, mine.text
    assert mine.headers["cache-control"] == "private, no-store"
    assert mine.json() == {
        "counts": [{"kind": "love", "count": 1}],
        "own_kind": "love",
        "can_react": True,
    }
    viewer = await call(owner, "GET", f"{path}/reactions")
    assert viewer.status_code == 200, viewer.text
    assert viewer.json()["own_kind"] is None
    assert viewer.json()["counts"] == mine.json()["counts"]
    assert (await block(owner, borrower)).status_code == 201
    assert (await call(borrower, "GET", f"{path}/reactions")).status_code == 404
    assert (
        await call(borrower, "PUT", f"{path}/reaction", {"kind": "like"}, key=key)
    ).status_code == 404


async def test_forum_current_area_and_read_only_alumnus(
    administrator: Account, owner: Account, borrower: Account, places: Places
) -> None:
    result = await call(
        administrator,
        "POST",
        f"{PANEL}/sections",
        {
            "name": "Synthetic dorm",
            "name_ru": "Тест",
            "dormitory_id": str(places.dubki),
        },
    )
    assert result.status_code == 201, result.text
    await confirm_areas(owner, AreaKind.DORMITORY)
    topic_id = await topic(owner, result.json()["id"])
    path = f"{FORUM}/topics/{topic_id}"
    read = f"{path}/reactions"
    action = f"{path}/reaction"
    assert (await call(borrower, "GET", read)).status_code == 404
    await confirm_areas(borrower, AreaKind.DORMITORY)
    key = str(uuid4())
    reaction = await call(borrower, "PUT", action, {"kind": "wow"}, key=key)
    assert reaction.status_code == 204, reaction.text
    assert (await call(owner, "GET", read)).json()["counts"] == [
        {"kind": "wow", "count": 1}
    ]
    db = borrower.auth.db
    await db.execute(
        update(User).where(User.id == user_id(borrower)).values(account_type="alumni")
    )
    await db.commit()
    readonly = await call(borrower, "GET", read)
    assert readonly.status_code == 200, readonly.text
    assert readonly.json() == {
        "counts": [{"kind": "wow", "count": 1}],
        "own_kind": "wow",
        "can_react": False,
    }
    assert (await call(borrower, "DELETE", action)).status_code == 403
    assert (
        await call(borrower, "PUT", action, {"kind": "wow"}, key=key)
    ).status_code == 403
    await db.execute(
        delete(Affiliation).where(
            Affiliation.user_id == user_id(borrower),
            Affiliation.kind == AreaKind.DORMITORY,
        )
    )
    await db.commit()
    assert (await call(borrower, "GET", read)).status_code == 404
