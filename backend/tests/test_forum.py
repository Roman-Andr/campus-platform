"""Forum rights, concurrent replies, moderation and retention on PostgreSQL."""

import asyncio
from datetime import timedelta
from typing import Any
from uuid import UUID, uuid4

import pytest
import time_machine
from sqlalchemy import select, update

from campus.core import clock
from campus.core.outbox import OutboxMessage
from campus.modules.communities.media import purge_publications
from campus.modules.identity import AreaKind, Role, User
from campus.modules.notifications import NotificationSettings
from campus.modules.publications import (
    CommentVersion,
    Publication,
    PublicationComment,
    purge_comments,
)
from tests.affiliation_helpers import account_id, confirm_areas
from tests.test_complaints import call, case_of, complain, decide, reason
from tests.test_disputes import administrator, grant, moderator
from tests.test_identity import Auth
from tests.test_listings import auth, borrower, owner, places, staff
from tests.test_profile import Account, Places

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

FORUM = "/api/v1/forum"
PANEL = "/api/v1/admin/forum"
MODERATION = "/api/v1/moderation/content"
TOPIC = {"title": "Running groups", "body": "Where do runners meet?"}


async def section(account: Account) -> str:
    result = await call(account, "GET", f"{FORUM}/sections")
    assert result.status_code == 200, result.text
    assert len(result.json()["items"]) >= 4
    return str(result.json()["items"][0]["id"])


async def topic(account: Account, section_id: str, **values: str) -> str:
    result = await call(
        account, "POST", f"{FORUM}/sections/{section_id}/topics", TOPIC | values
    )
    assert result.status_code == 201, result.text
    return str(result.json()["id"])


async def comment(account: Account, topic_path: str, **values: Any) -> dict[str, Any]:
    result = await call(
        account, "POST", f"{topic_path}/comments", {"body": "Reply"} | values
    )
    assert result.status_code == 201, result.text
    return dict(result.json())


@pytest.mark.parametrize(
    ("role", "solve", "close", "pin"),
    [
        ("author", 200, 200, 403),
        ("student", 403, 403, 403),
        ("employee", 403, 403, 403),
        ("moderator", 200, 200, 200),
        ("administrator", 403, 403, 403),
    ],
)
async def test_forum_public_permissions(  # noqa: PLR0913, PLR0917 - role matrix
    owner: Account,
    borrower: Account,
    staff: Account,
    moderator: Account,
    administrator: Account,
    role: str,
    solve: int,
    close: int,
    pin: int,
) -> None:
    actor = {
        "author": owner,
        "student": borrower,
        "employee": staff,
        "moderator": moderator,
        "administrator": administrator,
    }[role]
    area = await section(owner)
    topic_id = await topic(owner, area)
    if role != "author":
        await topic(actor, area)
    path = f"{FORUM}/topics/{topic_id}"
    await comment(actor, path)
    owned = 200 if role == "author" else 403
    assert (await call(actor, "PUT", path, TOPIC)).status_code == owned
    flags = (
        f"{PANEL}/topics/{topic_id}/flags" if role == "moderator" else f"{path}/flags"
    )
    assert (await call(actor, "PATCH", flags, {"solved": True})).status_code == solve
    until = (clock.now() + timedelta(days=1)).isoformat()
    assert (
        await call(actor, "PATCH", flags, {"pinned_until": until})
    ).status_code == pin
    assert (await call(actor, "PATCH", flags, {"closed": True})).status_code == close
    assert (await call(actor, "DELETE", path)).status_code == (
        204 if role == "author" else 403
    )


@pytest.mark.parametrize("kind", [AreaKind.DORMITORY, AreaKind.FACULTY])
async def test_forum_scoped_visibility_and_headman(  # noqa: PLR0913, PLR0917 - role fixtures
    owner: Account,
    borrower: Account,
    moderator: Account,
    administrator: Account,
    places: Places,
    reason: str,
    kind: AreaKind,
) -> None:
    area_id = places.dubki if kind == AreaKind.DORMITORY else places.economics
    payload = {"name": "Area", "name_ru": "Область", f"{kind.value}_id": str(area_id)}
    assert (
        await call(moderator, "POST", f"{PANEL}/sections", payload)
    ).status_code == 403
    created = await call(administrator, "POST", f"{PANEL}/sections", payload)
    assert created.status_code == 201, created.text
    area = created.json()["id"]
    assert (
        await call(owner, "POST", f"{FORUM}/sections/{area}/topics", TOPIC)
    ).status_code == 404
    await confirm_areas(owner, kind)
    topic_id = await topic(owner, area)
    path = f"{FORUM}/topics/{topic_id}"
    for account in (borrower, moderator, administrator):
        sections = (await call(account, "GET", f"{FORUM}/sections")).json()["items"]
        assert area not in {item["id"] for item in sections}
        assert (await call(account, "GET", path)).status_code == 404
    assert (await call(borrower, "GET", f"{FORUM}/search?q=running")).json()[
        "items"
    ] == []
    assert (
        await complain(borrower, "publication", topic_id, reason)
    ).status_code == 404
    await confirm_areas(borrower, kind)
    visible = await call(borrower, "GET", f"{FORUM}/search?q=running")
    assert [item["id"] for item in visible.json()["items"]] == [topic_id]
    await grant(borrower, Role.HEADMAN, places)
    answer = await comment(owner, path, body="Электрички ходят утром")
    assert (
        await call(borrower, "PATCH", f"{path}/flags", {"solved": True})
    ).status_code == 403
    expected = 200 if kind == AreaKind.DORMITORY else 403
    until = (clock.now() + timedelta(days=1)).isoformat()
    assert (
        await call(borrower, "PATCH", f"{path}/flags", {"pinned_until": until})
    ).status_code == expected
    assert (
        await call(borrower, "PATCH", f"{path}/flags", {"closed": True})
    ).status_code == expected
    hide = f"{MODERATION}/comment/{answer['id']}/hide"
    response = await call(borrower, "POST", hide, {"reason": "Review this"})
    assert response.status_code == (201 if kind == AreaKind.DORMITORY else 403), (
        response.text
    )
    if kind == AreaKind.DORMITORY:
        assert (await call(borrower, "GET", f"{FORUM}/search?q=электричка")).json()[
            "items"
        ] == []
        assert (
            await call(
                owner, "PUT", f"{path}/comments/{answer['id']}", {"body": "Edit"}
            )
        ).status_code == 409
    else:
        assert (await call(borrower, "GET", f"{FORUM}/search?q=электричка")).json()[
            "items"
        ][0]["id"] == topic_id


async def test_closed_nested_rate_limit_and_idempotency(
    owner: Account, borrower: Account
) -> None:
    area = await section(owner)
    path = f"{FORUM}/topics/{await topic(owner, area)}"
    another = f"{FORUM}/topics/{await topic(owner, area)}"
    root = await comment(owner, path, body="Волонтёры проводят занятия")
    child = await comment(borrower, path, parent_id=root["id"])
    assert child["quote"] == root["body"]
    body = {"body": "nested", "parent_id": child["id"]}
    assert (await call(borrower, "POST", f"{path}/comments", body)).status_code == 409
    assert (
        await call(
            borrower,
            "POST",
            f"{another}/comments",
            {"body": "wrong", "parent_id": root["id"]},
        )
    ).status_code == 404
    assert (
        await call(borrower, "POST", f"{path}/comments", {"body": "x" * 2001})
    ).status_code == 409
    assert (
        await call(owner, "PATCH", f"{path}/flags", {"closed": True})
    ).status_code == 200
    assert (
        await call(borrower, "POST", f"{path}/comments", {"body": "closed"})
    ).status_code == 409
    assert (
        await call(owner, "PATCH", f"{path}/flags", {"closed": False})
    ).status_code == 403
    result = await asyncio.gather(
        *(
            call(borrower, "POST", f"{another}/comments", {"body": f"Parallel {i}"})
            for i in range(10)
        )
    )
    assert sorted(item.status_code for item in result) == [201] * 9 + [429]
    limited = next(item for item in result if item.status_code == 429)
    assert limited.json()["code"] == "comment_rate_limit"
    key = str(uuid4())
    with time_machine.travel(clock.now() + timedelta(minutes=2), tick=False):
        response = await call(
            borrower,
            "POST",
            f"{another}/comments",
            {"body": "retry"},
            key=key,
        )
        replay = await call(
            borrower,
            "POST",
            f"{another}/comments",
            {"body": "retry"},
            key=key,
        )
        assert response.status_code == replay.status_code == 201
        assert response.json()["id"] == replay.json()["id"]


async def test_revision_evidence_autohide_delete_and_retention(
    auth: Auth,
    owner: Account,
    borrower: Account,
    moderator: Account,
    reason: str,
) -> None:
    auth.app.state.settings = auth.settings.model_copy(
        update={"complaint_hide_threshold": 0.25}
    )
    area = await section(owner)
    topic_id = await topic(owner, area, title="Bicycle repair")
    path = f"{FORUM}/topics/{topic_id}"
    root = await comment(borrower, path, body="Old text")
    child = await comment(owner, path, parent_id=root["id"])
    root_path = f"{path}/comments/{root['id']}"
    assert (await call(owner, "DELETE", root_path)).status_code == 403
    assert (
        await call(borrower, "PUT", root_path, {"body": "Current text"})
    ).status_code == 200
    report = await complain(owner, "comment", root["id"], reason)
    assert report.status_code == 201, report.text
    case_id = report.json()["case_id"]
    items = (await call(owner, "GET", f"{path}/comments")).json()["items"]
    assert [item["id"] for item in items] == [child["id"]]
    assert items[0]["quote"] is None
    evidence = await call(moderator, "GET", f"{PANEL}/cases/{case_id}/evidence")
    assert evidence.status_code == 200, evidence.text
    assert evidence.json()["versions"][0]["body"] == "Old text"
    case = await case_of(moderator, case_id)
    assert (
        await decide(moderator, case_id, "dismiss", case["version"])
    ).status_code == 200
    items = (await call(owner, "GET", f"{path}/comments")).json()["items"]
    assert items[-1]["quote"] == "Current text"
    report = await complain(borrower, "publication", topic_id, reason)
    assert report.status_code == 201, report.text
    assert (await call(borrower, "GET", f"{FORUM}/search?q=bicycles")).json()[
        "items"
    ] == []
    topic_case = await case_of(moderator, report.json()["case_id"])
    assert (
        await decide(moderator, topic_case["id"], "dismiss", topic_case["version"])
    ).status_code == 200
    assert (await call(borrower, "DELETE", root_path)).status_code == 204
    items = (await call(owner, "GET", f"{path}/comments")).json()["items"]
    assert (items[0]["status"], items[0]["body"], items[-1]["quote"]) == (
        "deleted",
        None,
        None,
    )
    deleted_topic = await topic(owner, area)
    deleted_path = f"{FORUM}/topics/{deleted_topic}"
    orphan = await comment(owner, deleted_path)
    assert (await call(owner, "DELETE", deleted_path)).status_code == 204
    assert (await call(borrower, "GET", f"{deleted_path}/comments")).status_code == 404
    expiry = clock.now() + auth.settings.publication_retention
    with time_machine.travel(expiry + timedelta(seconds=1), tick=False):
        async with auth.app.state.session_factory.begin() as db:
            await purge_comments(db, auth.settings)
            saved = await db.get_one(PublicationComment, UUID(root["id"]))
            assert saved.body is saved.author_id is None
            assert await db.get(PublicationComment, UUID(child["id"])) is not None
            assert await db.scalar(select(CommentVersion.id).limit(1)) is None
            assert await purge_publications(db, auth.settings) == 1
        async with auth.app.state.session_factory() as db:
            assert await db.get(Publication, UUID(deleted_topic)) is None
            assert await db.get(PublicationComment, UUID(orphan["id"])) is None


async def test_alumni_read_only(owner: Account, borrower: Account) -> None:
    area = await section(owner)
    path = f"{FORUM}/topics/{await topic(owner, area)}"
    async with owner.auth.app.state.session_factory.begin() as db:
        await db.execute(
            update(User)
            .where(User.id == account_id(borrower))
            .values(account_type="alumni")
        )
    assert (await call(borrower, "GET", path)).status_code == 200
    assert (
        await call(borrower, "POST", f"{FORUM}/sections/{area}/topics", TOPIC)
    ).status_code == 403
    assert (
        await call(borrower, "POST", f"{path}/comments", {"body": "Read only"})
    ).status_code == 403


@pytest.mark.parametrize("target_type", ["publication", "comment"])
async def test_queue_removal_requires_upheld_case(
    owner: Account,
    borrower: Account,
    moderator: Account,
    reason: str,
    target_type: str,
) -> None:
    area = await section(owner)
    topic_id = await topic(owner, area)
    path = f"{FORUM}/topics/{topic_id}"
    item = await comment(owner, path)
    target_id = topic_id if target_type == "publication" else item["id"]
    report = await complain(borrower, target_type, target_id, reason)
    assert report.status_code == 201, report.text
    case_id = report.json()["case_id"]
    removal = f"{PANEL}/cases/{case_id}/content"
    data = {"reason": "Remove after decision"}
    assert (await call(moderator, "DELETE", removal, data)).status_code == 409
    case = await case_of(moderator, case_id)
    upheld = await decide(moderator, case_id, "uphold", case["version"])
    assert upheld.status_code == 200, upheld.text
    assert (await call(borrower, "DELETE", removal, data)).status_code == 403
    removed = await call(moderator, "DELETE", removal, data)
    assert removed.status_code == 204, removed.text
    assert (await call(moderator, "DELETE", removal, data)).status_code == 409
    evidence = await call(moderator, "GET", f"{PANEL}/cases/{case_id}/evidence")
    assert evidence.json()["status"] == "deleted"
    if target_type == "publication":
        assert (await call(owner, "GET", path)).status_code == 404
    else:
        assert (await call(owner, "GET", f"{path}/comments")).json()["items"] == []


async def test_reply_notifications_respect_user_preference(
    owner: Account, borrower: Account, staff: Account
) -> None:
    area = await section(owner)
    topic_id = await topic(owner, area)
    path = f"{FORUM}/topics/{topic_id}"
    root = await comment(borrower, path)
    response = await comment(staff, path, parent_id=root["id"])
    settings = owner.auth.settings
    async with owner.auth.app.state.session_factory.begin() as db:
        jobs = await db.scalars(
            select(OutboxMessage.payload).where(
                OutboxMessage.topic == "notifications.send",
                OutboxMessage.payload["event_id"].as_string() == response["id"],
            )
        )
        assert {(job["type"], tuple(job["recipients"])) for job in jobs} == {
            ("forum.topic_reply", (str(account_id(owner)),)),
            ("forum.comment_reply", (str(account_id(borrower)),)),
        }
        db.add(
            NotificationSettings(
                user_id=account_id(owner),
                disabled_types=["forum.topic_reply"],
                quiet_hours_start=settings.notification_quiet_hours_start,
                quiet_hours_end=settings.notification_quiet_hours_end,
            )
        )
    later = await comment(staff, path)
    async with owner.auth.app.state.session_factory() as db:
        job = await db.scalar(
            select(OutboxMessage.id).where(
                OutboxMessage.topic == "notifications.send",
                OutboxMessage.payload["event_id"].as_string() == later["id"],
            )
        )
        assert job is None
