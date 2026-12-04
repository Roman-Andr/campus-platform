"""Community permissions, ownership races and evidence retention on PostgreSQL."""

import asyncio
from datetime import timedelta
from typing import Any
from uuid import UUID

import pytest
import time_machine
from sqlalchemy import select

from campus.core import clock
from campus.core.audit import AuditRecord
from campus.core.student_status import student_exited
from campus.modules.communities.media import purge_publications
from campus.modules.identity import Role, User
from campus.modules.publications import Publication, PublicationVersion
from tests.test_account_deletion import run_deletion
from tests.test_complaints import call, complain, decide, reason
from tests.test_disputes import administrator, grant, moderator, new_student
from tests.test_event_attendance import event_at
from tests.test_identity import Auth
from tests.test_listings import auth, borrower, owner, places, staff
from tests.test_profile import Account, Places
from tests.test_qr import user_id
from tests.test_sanctions import block_account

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

PAGES = "/api/v1/community-pages"
PANEL = "/api/v1/admin/community-pages"
POST = {"body": "Club news"}


async def club(account: Account) -> str:
    result = await call(account, "POST", f"{PAGES}/clubs", {"name": "Robotics"})
    assert result.status_code == 201, result.text
    return str(result.json()["id"])


async def member(account: Account, page: str, target: Account, operation: str) -> int:
    target_id = user_id(target)
    transfer = operation == "transfer"
    result = await call(
        account,
        "PUT" if transfer else "POST",
        f"{PAGES}/{page}/{operation}",
        {"user_id": str(target_id)},
    )
    return result.status_code


async def post(account: Account, page: str) -> dict[str, Any]:
    result = await call(account, "POST", f"{PAGES}/{page}/posts", POST)
    assert result.status_code == 201, result.text
    return dict(result.json())


async def test_club_permissions_and_retention(
    owner: Account,
    borrower: Account,
    staff: Account,
    moderator: Account,
    reason: str,
) -> None:
    auth = owner.auth
    assert (
        await call(staff, "POST", f"{PAGES}/clubs", {"name": "Staff club"})
    ).status_code == 403
    page = await club(owner)
    assert (
        await call(borrower, "POST", f"{PAGES}/{page}/posts", POST)
    ).status_code == 403
    assert (
        await call(moderator, "POST", f"{PAGES}/{page}/posts", POST)
    ).status_code == 403
    assert await member(owner, page, borrower, "editors") == 204
    assert await member(borrower, page, owner, "editors") == 403
    item = await post(borrower, page)
    assert item["page_name"] == "Robotics"
    assert "author_id" not in item
    path = f"{PAGES}/{page}/posts/{item['id']}"
    assert (await call(staff, "PUT", path, POST)).status_code == 403
    assert (await call(staff, "DELETE", path)).status_code == 403
    updated = await call(owner, "PUT", path, {"body": "Update", "closed": True})
    assert updated.status_code == 200, updated.text
    assert updated.json()["closed"] is True
    other = await post(owner, page)
    other_path = f"{PAGES}/{page}/posts/{other['id']}"
    assert (
        await call(borrower, "PUT", other_path, {"body": "Edited"})
    ).status_code == 200

    evidence_path = f"{PANEL}/posts/{item['id']}/evidence"
    assert (await call(moderator, "GET", evidence_path)).status_code == 404
    report = await complain(staff, "publication", item["id"], reason)
    assert report.status_code == 201, report.text
    assert (await call(staff, "GET", evidence_path)).status_code == 403
    evidence = await call(moderator, "GET", evidence_path)
    assert evidence.status_code == 200, evidence.text
    assert evidence.json()["versions"][0]["body"] == POST["body"]
    async with auth.app.state.session_factory() as db:
        audit = await db.scalar(
            select(AuditRecord).where(
                AuditRecord.object_id == UUID(item["id"]),
                AuditRecord.action == "community.post.publish",
            )
        )
        assert audit is not None
        assert audit.actor_id == user_id(borrower)

    assert (
        await call(owner, "DELETE", f"{PAGES}/{page}/editors/{user_id(borrower)}")
    ).status_code == 204
    assert (await call(borrower, "DELETE", path)).status_code == 204
    assert (await call(owner, "PUT", path, POST)).status_code == 409
    assert (await call(owner, "DELETE", path)).status_code == 409
    assert (await call(borrower, "DELETE", f"{PAGES}/{page}")).status_code == 403
    assert (await call(moderator, "DELETE", f"{PANEL}/{page}")).status_code == 403

    retention = auth.settings.publication_retention
    with time_machine.travel(
        clock.now() + retention - timedelta(minutes=1), tick=False
    ):
        async with auth.app.state.session_factory.begin() as db:
            assert await purge_publications(db, auth.settings) == 0
    with time_machine.travel(
        clock.now() + retention + timedelta(minutes=1), tick=False
    ):
        async with auth.app.state.session_factory.begin() as db:
            assert await purge_publications(db, auth.settings) == 1
        async with auth.app.state.session_factory() as db:
            assert await db.get(Publication, UUID(item["id"])) is None
            assert await db.get(Publication, UUID(other["id"])) is not None
            assert (
                await db.scalar(
                    select(PublicationVersion.id).where(
                        PublicationVersion.publication_id.in_(
                            [UUID(item["id"]), UUID(other["id"])]
                        )
                    )
                )
                is None
            )


async def test_club_editor_limit_and_accepted_transfer(
    auth: Auth,
    owner: Account,
    borrower: Account,
    places: Places,
) -> None:
    auth.app.state.settings = auth.settings.model_copy(
        update={"club_coeditor_limit": 1}
    )
    other = await new_student(auth, places, 44)
    page = await club(owner)
    statuses = await asyncio.gather(
        member(owner, page, borrower, "editors"),
        member(owner, page, other, "editors"),
    )
    assert sorted(statuses) == [204, 409]
    assert await member(owner, page, borrower, "transfer") == 204
    accept = f"{PAGES}/{page}/transfer/accept"
    assert (await call(other, "POST", accept)).status_code == 403
    pending = await call(owner, "GET", f"{PAGES}/{page}")
    assert pending.json()["owner_id"] == str(user_id(owner))
    responses = await asyncio.gather(
        call(borrower, "POST", accept), call(borrower, "POST", accept)
    )
    assert sorted(response.status_code for response in responses) == [204, 403]
    accepted = await call(borrower, "GET", f"{PAGES}/{page}")
    assert accepted.json()["owner_id"] == str(user_id(borrower))
    assert accepted.json()["transfer_to_id"] is None


async def test_successor_freeze_and_forced_transfer(
    auth: Auth,
    owner: Account,
    borrower: Account,
    moderator: Account,
    places: Places,
) -> None:
    other = await new_student(auth, places, 45)
    page = await club(owner)
    empty = await club(owner)
    assert await member(owner, page, borrower, "editors") == 204
    assert await member(owner, page, other, "editors") == 204
    owner_id = user_id(owner)
    async with auth.app.state.session_factory.begin() as db:
        user = await db.get_one(User, owner_id, with_for_update=True)
        user.account_type = "alumni"
        await student_exited(db, owner_id)
    successor = await call(borrower, "GET", f"{PAGES}/{page}")
    assert successor.json()["owner_id"] == str(user_id(borrower))
    frozen = await call(other, "GET", f"{PAGES}/{empty}")
    assert frozen.json()["frozen"]
    assert frozen.json()["owner_id"] is None
    assert (
        await call(other, "POST", f"{PAGES}/{empty}/posts", POST)
    ).status_code == 409
    force = await call(
        moderator, "PUT", f"{PANEL}/{empty}/transfer", {"user_id": str(user_id(other))}
    )
    assert force.status_code == 204, force.text
    await post(other, empty)


async def test_panel_club_management_permissions(
    owner: Account,
    borrower: Account,
    administrator: Account,
    moderator: Account,
) -> None:
    page = await club(owner)
    owner_page = await club(owner)
    assert (await call(owner, "DELETE", f"{PAGES}/{owner_page}")).status_code == 204
    assert (await call(owner, "GET", f"{PAGES}/{owner_page}")).status_code == 404
    for reviewer in (moderator, administrator):
        assert await member(owner, page, borrower, "editors") == 204
        assert await member(reviewer, page, borrower, "editors") == 403
        assert await member(borrower, page, owner, "transfer") == 403
        assert (await call(borrower, "DELETE", f"{PAGES}/{page}")).status_code == 403
        editor_path = f"{PAGES}/{page}/editors/{user_id(borrower)}"
        assert (await call(borrower, "DELETE", editor_path)).status_code == 403
        editor = f"{PANEL}/{page}/editors/{user_id(borrower)}"
        assert (await call(borrower, "DELETE", editor)).status_code == 403
        assert (await call(reviewer, "DELETE", editor)).status_code == 204
        assert (
            await call(borrower, "POST", f"{PAGES}/{page}/posts", POST)
        ).status_code == 403

    target = {"user_id": str(user_id(borrower))}
    transfer = f"{PANEL}/{page}/transfer"
    assert (await call(owner, "PUT", transfer, target)).status_code == 403
    assert (await call(administrator, "PUT", transfer, target)).status_code == 204
    assert (await call(owner, "DELETE", f"{PAGES}/{page}")).status_code == 403
    assert (await call(administrator, "DELETE", f"{PANEL}/{page}")).status_code == 204


@pytest.mark.parametrize("kind", ["dormitory", "faculty"])
async def test_area_page_role_and_scope(  # noqa: PLR0913, PLR0917 - role fixtures
    administrator: Account,
    moderator: Account,
    borrower: Account,
    owner: Account,
    places: Places,
    kind: str,
) -> None:
    area_id = places.dubki if kind == "dormitory" else places.economics
    data = {"name": "Official notices", "kind": kind, "area_id": str(area_id)}
    assert (await call(moderator, "POST", f"{PANEL}/areas", data)).status_code == 403
    response = await call(administrator, "POST", f"{PANEL}/areas", data)
    assert response.status_code == 201, response.text
    page = response.json()["id"]
    assert (
        await call(administrator, "POST", f"{PANEL}/areas", data)
    ).status_code == 409
    assert (await call(owner, "POST", f"{PAGES}/{page}/posts", POST)).status_code == 403
    await grant(owner, Role.HEADMAN, places)
    scoped_post = await call(owner, "POST", f"{PAGES}/{page}/posts", POST)
    assert scoped_post.status_code == (201 if kind == "dormitory" else 403)
    assert (
        await call(borrower, "POST", f"{PAGES}/{page}/posts", POST)
    ).status_code == 403
    item = await post(administrator, page)
    assert item["page_name"] == "Official notices"
    path = f"{PAGES}/{page}/posts/{item['id']}"
    assert (await call(moderator, "PUT", path, POST)).status_code == 403
    assert (await call(moderator, "DELETE", path)).status_code == 403
    scope_status = 200 if kind == "dormitory" else 403
    assert (await call(owner, "PUT", path, POST)).status_code == scope_status
    assert (await call(administrator, "PUT", path, POST)).status_code == 200
    hide = f"/api/v1/moderation/content/publication/{item['id']}/hide"
    assert (
        await call(borrower, "POST", hide, {"reason": "Check this"})
    ).status_code == 403
    result = await call(owner, "POST", hide, {"reason": "Check this"})
    assert result.status_code == (201 if kind == "dormitory" else 403)
    if kind == "dormitory":
        read = await call(administrator, "GET", f"{PAGES}/{page}/posts")
        hidden = next(post for post in read.json()["items"] if post["id"] == item["id"])
        assert hidden["hide_source"] == "headman"
        assert (await call(administrator, "PUT", path, POST)).status_code == 409
        assert (await call(owner, "POST", hide, {"reason": "Again"})).status_code == 409
        assert (await call(owner, "DELETE", path)).status_code == 204
        assert (await call(owner, "POST", hide, {"reason": "Again"})).status_code == 409
    else:
        assert (await call(owner, "DELETE", path)).status_code == 403
        assert (await call(administrator, "DELETE", path)).status_code == 204


async def test_reports_hide_and_restore_page_posts(
    auth: Auth,
    owner: Account,
    borrower: Account,
    moderator: Account,
    reason: str,
) -> None:
    auth.app.state.settings = auth.settings.model_copy(
        update={"complaint_hide_threshold": 0.25}
    )
    page = await club(owner)
    item = await post(owner, page)
    reported = await complain(borrower, "publication", item["id"], reason)
    assert reported.status_code == 201, reported.text
    public = await call(borrower, "GET", f"{PAGES}/{page}/posts")
    assert public.json()["items"] == []
    hidden = await call(owner, "GET", f"{PAGES}/{page}/posts")
    assert hidden.json()["items"][0]["hide_source"] == "automatic"
    case = await call(
        moderator, "GET", f"/api/v1/admin/complaint-cases/{reported.json()['case_id']}"
    )
    assert case.status_code == 200, case.text
    result = await decide(
        moderator, reported.json()["case_id"], "dismiss", case.json()["version"]
    )
    assert result.status_code == 200, result.text
    restored = await call(borrower, "GET", f"{PAGES}/{page}/posts")
    assert restored.json()["items"][0]["status"] == "published"


async def test_listing_tags_keep_editor_attribution(
    owner: Account, borrower: Account
) -> None:
    page = await club(owner)
    assert await member(owner, page, borrower, "editors") == 204
    start = clock.now() + timedelta(hours=2)
    event = await event_at(
        borrower, start, start + timedelta(hours=1), club_page_id=page
    )
    assert event["club_page_id"] == page
    assert event["author_id"] == str(user_id(borrower))
    listing_id = event["id"]
    feed = await call(owner, "GET", f"/api/v1/listings?club_page_id={page}")
    assert [item["id"] for item in feed.json()["items"]] == [listing_id]
    tag_path = f"{PAGES}/{page}/listing-tag"
    assert (
        await call(owner, "PUT", tag_path, {"listing_id": listing_id})
    ).status_code == 403
    detach = await call(
        borrower, "PUT", tag_path, {"listing_id": listing_id, "tagged": False}
    )
    assert detach.status_code == 204
    assert (await call(owner, "GET", f"/api/v1/listings?club_page_id={page}")).json()[
        "items"
    ] == []


async def test_permanent_block_promotes_coeditor(
    owner: Account,
    borrower: Account,
    moderator: Account,
) -> None:
    page = await club(owner)
    assert await member(owner, page, borrower, "editors") == 204
    await block_account(moderator, owner)
    result = await call(borrower, "GET", f"{PAGES}/{page}")
    assert result.json()["owner_id"] == str(user_id(borrower))
    await post(borrower, page)


async def test_anonymization_promotes_only_when_account_is_deleted(
    auth: Auth,
    owner: Account,
    borrower: Account,
) -> None:
    auth.settings = auth.settings.model_copy(
        update={"account_deletion_delay": timedelta(minutes=1)}
    )
    auth.app.state.settings = auth.settings
    page = await club(owner)
    assert await member(owner, page, borrower, "editors") == 204
    requested = await call(owner, "POST", "/api/v1/me/account-deletion")
    assert requested.status_code == 200, requested.text
    pending = await call(borrower, "GET", f"{PAGES}/{page}")
    assert pending.json()["owner_id"] == str(user_id(owner))
    with time_machine.travel(clock.now() + timedelta(minutes=2), tick=False):
        assert await run_deletion(auth) == 1
        inherited = await call(borrower, "GET", f"{PAGES}/{page}")
        assert inherited.json()["owner_id"] == str(user_id(borrower))


async def test_moderator_removal_can_be_appealed(
    auth: Auth,
    owner: Account,
    moderator: Account,
    administrator: Account,
) -> None:
    page = await club(owner)
    item = await post(owner, page)
    removed = await call(
        moderator,
        "DELETE",
        f"{PANEL}/posts/{item['id']}",
        {"reason": "Rules violation"},
    )
    assert removed.status_code == 204, removed.text
    async with auth.app.state.session_factory() as db:
        record = await db.get_one(Publication, UUID(item["id"]))
        assert record.status == "deleted"
        decision_id = str(record.moderation_decision_id)
    appeal = await call(
        owner,
        "POST",
        "/api/v1/appeals",
        {"decision_id": decision_id, "reason": "This post follows the rules"},
    )
    assert appeal.status_code == 201, appeal.text
    path = f"/api/v1/admin/appeals/{appeal.json()['id']}/decision"
    decision = {"outcome": "upheld", "reason": "The post follows the rules"}
    assert (await call(moderator, "POST", path, decision)).status_code == 403
    accepted = await call(administrator, "POST", path, decision)
    assert accepted.status_code == 200, accepted.text
    restored = await call(owner, "GET", f"{PAGES}/{page}/posts")
    assert restored.json()["items"][0]["status"] == "published"
