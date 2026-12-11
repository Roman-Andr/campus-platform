"""Poll permissions, ballot races, anonymity and retention on PostgreSQL."""

import asyncio
from datetime import timedelta
from typing import Any
from uuid import UUID, uuid4

import pytest
import time_machine
from sqlalchemy import func, select, update

from campus.core import clock
from campus.core.audit import AuditRecord
from campus.modules.communities.media import purge_publications
from campus.modules.identity import Affiliation, Role, User
from campus.modules.publications.models import PollVote
from tests.affiliation_helpers import confirm_areas
from tests.test_community_pages import PAGES, PANEL, club, member
from tests.test_complaints import call, complain, decide, reason
from tests.test_disputes import administrator, grant, moderator, new_student
from tests.test_listings import auth, borrower, owner, places, staff
from tests.test_profile import Account, Places
from tests.test_qr import user_id

__all__ = [
    "administrator",
    "auth",
    "borrower",
    "moderator",
    "owner",
    "places",
    "reason",
    "staff",
]


def definition(**settings: Any) -> dict[str, Any]:
    return {"body": "Which day?", "poll": {"options": ["Monday", "Friday"], **settings}}


async def publish(account: Account, page: str, **settings: Any) -> dict[str, Any]:
    response = await call(
        account, "POST", f"{PAGES}/{page}/posts", definition(**settings)
    )
    assert response.status_code == 201, response.text
    return dict(response.json())


def post_path(page: str, post: dict[str, Any]) -> str:
    return f"{PAGES}/{page}/posts/{post['id']}"


def options(post: dict[str, Any]) -> tuple[str, str]:
    first, second = post["poll"]["options"]
    return str(first["id"]), str(second["id"])


async def read(account: Account, page: str) -> dict[str, Any]:
    result = await call(account, "GET", f"{PAGES}/{page}/posts")
    assert result.status_code == 200, result.text
    assert result.headers["cache-control"] == "private, no-store"
    return dict(result.json()["items"][0]["poll"])


async def subscribe(account: Account, page: str) -> None:
    assert (
        await call(account, "PUT", f"{PAGES}/{page}/subscription")
    ).status_code == 204


async def test_club_poll_role_matrix(  # noqa: PLR0913, PLR0917 - role fixtures
    owner: Account,
    borrower: Account,
    staff: Account,
    moderator: Account,
    administrator: Account,
    places: Places,
) -> None:
    page = await club(owner)
    await grant(owner, Role.HEADMAN, places)
    alumni = await new_student(owner.auth, places, 81)
    await subscribe(alumni, page)
    await owner.auth.db.execute(
        update(User).where(User.id == user_id(alumni)).values(account_type="alumni")
    )
    await owner.auth.db.commit()

    for outsider in (borrower, staff, moderator, administrator, alumni):
        assert (
            await call(outsider, "POST", f"{PAGES}/{page}/posts", definition())
        ).status_code == 403
    item = await publish(owner, page)
    first, _ = options(item)
    path = f"{post_path(page, item)}/vote"
    for account in (owner, borrower, staff, moderator, administrator):
        payload = {"option_ids": [first]}
        assert (await call(account, "PUT", path, payload)).status_code == 403
        await subscribe(account, page)
        assert (await call(account, "PUT", path, payload)).status_code == 204
    assert (await call(alumni, "PUT", path, {"option_ids": [first]})).status_code == 403
    assert (await read(alumni, page))["total_votes"] == 5
    voters_url = f"{post_path(page, item)}/options/{first}/voters?size=2"
    voters = (await call(alumni, "GET", voters_url)).json()
    assert len(voters["items"]) == 2
    next_page = (
        await call(alumni, "GET", f"{voters_url}&cursor={voters['next_page']}")
    ).json()
    assert {row["id"] for row in voters["items"]}.isdisjoint(
        row["id"] for row in next_page["items"]
    )


@pytest.mark.parametrize("kind", ["dormitory", "faculty"])
async def test_area_poll_needs_current_membership(  # noqa: PLR0913, PLR0917 - role fixtures
    owner: Account,
    borrower: Account,
    staff: Account,
    moderator: Account,
    administrator: Account,
    places: Places,
    kind: str,
) -> None:
    area = places.dubki if kind == "dormitory" else places.economics
    created = await call(
        administrator,
        "POST",
        f"{PANEL}/areas",
        {"kind": kind, "area_id": str(area), "name": "Notices"},
    )
    assert created.status_code == 201, created.text
    page = created.json()["id"]
    await grant(owner, Role.HEADMAN, places)
    await confirm_areas(owner)
    response = await call(owner, "POST", f"{PAGES}/{page}/posts", definition())
    assert response.status_code == (201 if kind == "dormitory" else 403)
    item = await publish(administrator, page)
    first, _ = options(item)
    path = f"{post_path(page, item)}/vote"
    payload = {"option_ids": [first]}
    for outsider in (borrower, staff, moderator, administrator):
        assert (await call(outsider, "PUT", path, payload)).status_code == 403
    assert (await call(owner, "PUT", path, payload)).status_code == 204
    assert (
        await call(borrower, "GET", f"{post_path(page, item)}/options/{first}/voters")
    ).status_code == 403
    await confirm_areas(borrower)
    assert (await call(borrower, "PUT", path, payload)).status_code == 204
    for role in (Role.MODERATOR, Role.ADMINISTRATOR):
        student = await new_student(
            owner.auth, places, 82 if role == Role.MODERATOR else 83
        )
        await grant(student, role)
        await confirm_areas(student)
        assert (await call(student, "PUT", path, payload)).status_code == 204
    change = (
        {"expires_at": clock.now()}
        if kind == "dormitory"
        else {"state": "revoked", "revocation_reason": "Membership ended"}
    )
    await owner.auth.db.execute(
        update(Affiliation)
        .where(Affiliation.user_id == user_id(owner), Affiliation.kind == kind)
        .values(**change)
    )
    await owner.auth.db.commit()
    assert (await call(owner, "PUT", path, payload)).status_code == 403


async def test_ballot_race_and_locked_definition(
    owner: Account, borrower: Account
) -> None:
    page = await club(owner)
    await member(owner, page, borrower, "editors")
    item = await publish(borrower, page)
    path = post_path(page, item)
    first, second = options(item)
    assert (
        await call(owner, "PUT", path, definition(anonymous=True))
    ).status_code == 200
    await subscribe(borrower, page)
    ids = {"option_ids": [first]}
    missing = await borrower.auth.client.put(
        f"{path}/vote", json=ids, headers=borrower.headers
    )
    assert missing.status_code == 400
    assert missing.headers["content-type"].startswith("application/problem+json")
    for invalid in ([], [first, second], [first, first], [str(uuid4())]):
        denied = await call(borrower, "PUT", f"{path}/vote", {"option_ids": invalid})
        assert denied.status_code == 409
        assert denied.headers["content-type"].startswith("application/problem+json")

    key = str(uuid4())
    first_call, second_call = await asyncio.gather(
        call(borrower, "PUT", f"{path}/vote", ids, key),
        call(borrower, "PUT", f"{path}/vote", {"option_ids": [second]}),
    )
    assert sorted((first_call.status_code, second_call.status_code)) == [204, 409]
    if first_call.status_code == 204:
        assert (
            await call(borrower, "PUT", f"{path}/vote", ids, key)
        ).status_code == 204

    tally = await read(borrower, page)
    assert tally["total_votes"] == 1
    assert len(tally["my_option_ids"]) == 1
    assert tally["can_vote"] is False
    assert (
        await owner.auth.db.scalar(
            select(func.count())
            .select_from(PollVote)
            .where(PollVote.poll_id == UUID(item["id"]))
        )
        == 1
    )
    assert (
        await call(owner, "PUT", path, definition(anonymous=False))
    ).status_code == 409
    assert (
        await call(owner, "PUT", path, definition(anonymous=True, options=["A", "B"]))
    ).status_code == 409
    assert (await call(owner, "PUT", path, {"body": "News"})).status_code == 409


async def test_poll_option_limits_and_stale_ids(owner: Account) -> None:
    page = await club(owner)
    posts = f"{PAGES}/{page}/posts"
    for labels in (["One"], ["A", "a"], [" A ", ""], [str(i) for i in range(11)]):
        assert (
            await call(owner, "POST", posts, definition(options=labels))
        ).status_code == 409
    item = await publish(owner, page)
    path = post_path(page, item)
    reply = await call(owner, "PUT", path, definition(options=["Today", "Tomorrow"]))
    assert reply.status_code == 200, reply.text
    await subscribe(owner, page)
    assert (
        await call(owner, "PUT", f"{path}/vote", {"option_ids": [options(item)[0]]})
    ).status_code == 409


async def test_anonymous_changes_deadline_and_moderation(  # noqa: PLR0913, PLR0917 - role fixtures
    owner: Account,
    borrower: Account,
    staff: Account,
    moderator: Account,
    administrator: Account,
    reason: str,
) -> None:
    auth = owner.auth
    auth.app.state.settings = auth.settings.model_copy(
        update={"complaint_hide_threshold": 0.25}
    )
    page = await club(owner)
    deadline = clock.now() + timedelta(minutes=2)
    item = await publish(
        owner,
        page,
        anonymous=True,
        multiple=True,
        allow_changes=True,
        ends_at=deadline.isoformat(),
    )
    first, second = options(item)
    path = post_path(page, item)
    vote = f"{path}/vote"
    await subscribe(borrower, page)
    await subscribe(staff, page)
    assert (
        await call(borrower, "PUT", vote, {"option_ids": [first, second]})
    ).status_code == 204
    assert (
        await call(borrower, "PUT", vote, {"option_ids": [second]})
    ).status_code == 204
    before = await read(borrower, page)
    assert before["my_option_ids"] == [second]
    assert [option["votes"] for option in before["options"]] == [0, 1]
    assert before["total_votes"] == 1
    with time_machine.travel(deadline, tick=False):
        for account in (borrower, staff):
            assert (
                await call(account, "PUT", vote, {"option_ids": [first]})
            ).status_code == 409
        assert (await read(borrower, page))["expired"] is True

    for viewer in (owner, moderator, administrator):
        result = await read(viewer, page)
        assert result["my_option_ids"] == []
        assert str(user_id(borrower)) not in str(result)
        assert (
            await call(viewer, "GET", f"{path}/options/{second}/voters")
        ).status_code == 404
    assert (
        await auth.db.scalar(
            select(func.count())
            .select_from(AuditRecord)
            .where(
                AuditRecord.actor_id == user_id(borrower),
                AuditRecord.object_id == UUID(item["id"]),
            )
        )
        == 0
    )
    reported = await complain(borrower, "publication", item["id"], reason)
    assert reported.status_code == 201, reported.text
    assert (await call(owner, "PUT", path, definition())).status_code == 409
    assert (
        await call(borrower, "PUT", vote, {"option_ids": [first]})
    ).status_code == 409
    evidence_path = f"{PANEL}/posts/{item['id']}/evidence"
    for viewer in (moderator, administrator):
        evidence = await call(viewer, "GET", evidence_path)
        assert evidence.status_code == 200, evidence.text
        tally = evidence.json()["post"]["poll"]
        assert tally["total_votes"] == 1
        assert tally["my_option_ids"] == []
        assert str(user_id(borrower)) not in evidence.text
    case_id = reported.json()["case_id"]
    case = await call(moderator, "GET", f"/api/v1/admin/complaint-cases/{case_id}")
    assert (
        await decide(moderator, case_id, "dismiss", case.json()["version"])
    ).status_code == 200
    assert (await read(borrower, page))["my_option_ids"] == [second]
    assert (await call(owner, "DELETE", path)).status_code == 204
    for method, target, data in (
        ("PUT", vote, {"option_ids": [first]}),
        ("PUT", path, definition()),
        ("DELETE", path, None),
    ):
        assert (
            await call(owner if target == path else borrower, method, target, data)
        ).status_code == 409
    assert (await call(owner, "GET", f"{PAGES}/{page}/posts")).json()["items"] == []
    with time_machine.travel(
        clock.now() + auth.settings.publication_retention, tick=False
    ):
        async with auth.app.state.session_factory() as db, db.begin():
            assert await purge_publications(db, auth.settings) == 1
            assert await db.scalar(select(func.count()).select_from(PollVote)) == 0
