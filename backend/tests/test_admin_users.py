"""Administrator user directory and card over the real panel API."""

import asyncio
from datetime import timedelta
from uuid import uuid4

import httpx2
import pytest
import time_machine
from sqlalchemy import delete, update

from campus.core import clock
from campus.modules.identity.models import SecondFactor, Session, User, UserEmail
from campus.modules.identity.restrictions import AccountBlock
from tests.test_chat import create_chat, send_message
from tests.test_complaints import add_reason, complain
from tests.test_listings import publish, reserve
from tests.test_profile import Account
from tests.test_role_assignment import Staff, auth, places, records, staff
from tests.test_role_assignment import delete as revoke

__all__ = ["auth", "places", "staff"]

USERS = "/api/v1/admin/users"
CASE = "/api/v1/admin/complaint-cases"
VIEW = "administration.user.view"


async def get(
    account: Account, path: str = USERS, **params: str | int
) -> httpx2.Response:
    return await account.auth.client.get(path, headers=account.headers, params=params)


def assert_problem(response: httpx2.Response, status: int, code: str) -> None:
    assert response.status_code == status, response.text
    assert response.headers["content-type"] == "application/problem+json"
    assert response.json()["code"] == code


@pytest.mark.parametrize(
    ("actor", "status"),
    [
        ("admin", 200),
        ("moderator", 403),
        ("headman", 403),
        ("student", 403),
        ("employee", 403),
        ("alumni", 403),
        ("former_employee", 403),
    ],
)
async def test_directory_role_matrix(staff: Staff, actor: str, status: int) -> None:
    account = staff.account(actor)
    for path in (USERS, f"{USERS}/{staff.id('student')}"):
        response = await get(account, path)
        assert response.status_code == status, response.text
        if status == 403:
            assert_problem(response, 403, "forbidden")
    denied_or_missing = await get(account, f"{USERS}/{uuid4()}")
    expected = (404, "not_found") if actor == "admin" else (403, "forbidden")
    assert_problem(denied_or_missing, *expected)
    rows = await records(staff.auth.db, VIEW)
    assert len(rows) == int(actor == "admin")


async def test_panel_session_and_live_role_required(staff: Staff) -> None:
    admin = staff.account("admin")
    other_admin = staff.account("second_admin")
    assert_problem(await staff.auth.client.get(USERS), 401, "unauthorized")
    assert (
        await revoke(other_admin, staff.id("admin"), staff.assignment("admin"))
    ).status_code == 204
    assert_problem(await get(admin), 403, "forbidden")
    assert_problem(await get(admin, f"{USERS}/{staff.id('student')}"), 403, "forbidden")
    await staff.auth.db.execute(
        update(Session)
        .where(Session.user_id == staff.id("second_admin"))
        .values(second_factor_at=None)
    )
    await staff.auth.db.commit()
    assert_problem(await get(other_admin), 403, "second_factor_required")


async def test_search_literals_filters_and_concurrent_insert(staff: Staff) -> None:
    admin = staff.account("admin")
    db = staff.auth.db
    needle_id = staff.id("student")
    await db.execute(
        update(User).where(User.id == needle_id).values(first_name=r"A%_\/'")
    )
    await db.commit()
    for query in (r"%_\/'", "  STUDENT@university.example  ", str(needle_id)):
        result = await get(admin, q=query)
        assert result.status_code == 200, result.text
        assert [row["id"] for row in result.json()["items"]] == [str(needle_id)]
    assert (await get(admin, q="\x00")).status_code == 422

    filtered = await get(admin, q="o'NEIL иван", role="headman", account_type="student")
    assert filtered.status_code == 200, filtered.text
    [headman] = filtered.json()["items"]
    assert headman["id"] == str(staff.id("headman"))
    assert (
        await get(
            admin,
            dormitory_id=headman["dormitory_id"],
            role="headman",
            city_id=headman["city_id"],
            faculty_id=headman["faculty_id"],
        )
    ).json()["items"] == [headman]
    assert (await get(admin, role="headman", account_type="employee")).json()[
        "items"
    ] == []

    full = (await get(admin)).json()["items"]
    first = (await get(admin, q=" ", size=3)).json()
    assert first["items"] == full[:3]
    cursor = first["next_page"]
    newer, second = await asyncio.gather(
        staff.auth.login(email="newer@university.example"), get(admin, cursor=cursor)
    )
    assert second.status_code == 200, second.text
    assert second.json() == {"items": full[3:], "next_page": None}
    assert (await get(admin)).json()["items"][0]["id"] == newer["user"]["id"]
    assert_problem(
        await get(admin, role="headman", cursor=cursor), 400, "invalid_cursor"
    )
    assert_problem(await get(admin, cursor="bad-token"), 400, "invalid_cursor")
    searches = await records(db, "administration.user.search")
    assert searches
    assert all(row.object_id is None and row.details is None for row in searches)


async def test_card_domain_histories_and_audit(staff: Staff) -> None:  # noqa: PLR0915
    db = staff.auth.db
    admin = staff.account("admin")
    subject, other = staff.account("headman"), staff.account("student")
    subject_id = staff.id("headman")
    path = f"{USERS}/{subject_id}"
    owned, joined = await publish(subject), await publish(other)
    owned_interaction = await reserve(other, owned)
    joined_interaction = await reserve(subject, joined)
    assert owned_interaction.status_code == joined_interaction.status_code == 201
    chat = await create_chat(other, subject)
    assert chat.status_code == 201, chat.text
    message = await send_message(subject, chat.json()["id"], "secret chat text")
    reason = await add_reason(staff.auth, "spam")
    against = await complain(
        other, "message", message.json()["id"], reason, comment="private evidence"
    )
    filed = await complain(subject, "listing", joined["id"], reason)
    assert against.status_code == filed.status_code == 201
    db.add(SecondFactor(user_id=subject_id, secret_sealed=b"example-opaque-secret"))
    await db.commit()

    first = await get(admin, path, size=1)
    assert first.status_code == 200, first.text
    assert first.headers["cache-control"] == "private, no-store"
    card = first.json()
    assert card["profile"]["id"] == str(subject_id)
    assert card["profile"]["course"] == 2
    assert [row["id"] for row in card["roles"]] == [str(staff.assignment("headman"))]
    [interaction] = card["interactions"]["items"]
    assert interaction["id"] == joined_interaction.json()["id"]
    assert not interaction["is_listing_author"]
    assert interaction["status"] == joined_interaction.json()["status"]
    [reported] = card["complaints"]["items"]
    assert reported["id"] == filed.json()["case_id"]
    assert reported["is_reporter"]
    assert not reported["is_subject"]
    second = await get(
        admin,
        path,
        size=1,
        cursor=card["interactions"]["next_page"],
        complaints_cursor=card["complaints"]["next_page"],
    )
    assert second.status_code == 200, second.text
    [interaction] = second.json()["interactions"]["items"]
    assert interaction["id"] == owned_interaction.json()["id"]
    assert interaction["is_listing_author"]
    [reported_against] = second.json()["complaints"]["items"]
    assert reported_against["id"] == against.json()["case_id"]
    assert not reported_against["is_reporter"]
    assert reported_against["is_subject"]
    assert set(reported_against) == {
        "id",
        "target_type",
        "status",
        "opened_at",
        "is_reporter",
        "is_subject",
    }
    assert_problem(
        await get(other, f"{CASE}/{reported_against['id']}"), 403, "forbidden"
    )
    assert (await get(admin, f"{CASE}/{reported_against['id']}")).status_code == 200
    assert_problem(
        await get(admin, path, blocks_cursor=card["complaints"]["next_page"]),
        400,
        "invalid_cursor",
    )
    assert_problem(
        await get(
            admin,
            f"{USERS}/{staff.id('student')}",
            cursor=card["interactions"]["next_page"],
        ),
        400,
        "invalid_cursor",
    )
    for secret in (
        "secret chat text",
        "private evidence",
        "example-opaque-secret",
        "message_ids",
        "refresh_token",
        "secret_sealed",
        "totp",
    ):
        assert secret not in first.text + second.text
    assert (
        await revoke(admin, subject_id, staff.assignment("headman"))
    ).status_code == 204
    views = await asyncio.gather(get(admin, path), get(admin, path))
    assert all(view.status_code == 200 and view.json()["roles"] == [] for view in views)

    actions = await records(db, VIEW)
    assert len(actions) == 4
    for action in actions:
        assert action.actor_id == staff.id("admin")
        assert action.object_id == subject_id
        assert action.participant_ids == [subject_id]
        assert (action.before, action.after, action.details, action.reason) == (
            None,
            None,
            None,
            None,
        )


async def test_block_expiry_lift_and_history_cursor(staff: Staff) -> None:
    admin = staff.account("admin")
    subject_id = staff.id("student")
    path = f"{USERS}/{subject_id}"
    now = clock.now()
    ends_at = now + timedelta(minutes=1)
    timed = AccountBlock(
        user_id=subject_id,
        actor_id=staff.id("admin"),
        decision_id=uuid4(),
        created_at=now,
        ends_at=ends_at,
        reason="moderation note",
    )
    lifted = AccountBlock(
        user_id=subject_id,
        actor_id=staff.id("admin"),
        decision_id=uuid4(),
        created_at=now - timedelta(minutes=1),
        lifted_at=now,
        reason="old note",
    )
    staff.auth.db.add_all((timed, lifted))
    await staff.auth.db.commit()
    first = await get(admin, path, size=1)
    assert first.status_code == 200, first.text
    blocks = first.json()["blocks"]
    [row] = blocks["items"]
    assert row["active"]
    assert row["decision_id"] == str(timed.decision_id)
    second = await get(admin, path, size=1, blocks_cursor=blocks["next_page"])
    assert second.status_code == 200, second.text
    [row] = second.json()["blocks"]["items"]
    assert row["lifted_at"] is not None
    assert not row["active"]
    async with time_machine.travel(ends_at, tick=False):
        expired = await get(admin, path, size=1)
    assert expired.status_code == 200, expired.text
    [row] = expired.json()["blocks"]["items"]
    assert not row["active"]


async def test_card_uses_current_profile_and_verified_primary(staff: Staff) -> None:
    admin = staff.account("admin")
    subject_id = staff.id("student")
    path = f"{USERS}/{subject_id}"
    db = staff.auth.db
    backup = "backup@private.example"
    db.add(
        UserEmail(
            user_id=subject_id, email=backup, kind="backup", verified_at=clock.now()
        )
    )
    await db.commit()
    assert (await get(admin, q=backup)).json()["items"] == []
    response = await get(admin, path)
    assert response.status_code == 200, response.text
    assert backup not in response.text
    assert response.json()["profile"]["email"] == "student@university.example"

    # Represent #76's post-scrub identity data while keeping the foreign-key ID.
    await db.execute(delete(UserEmail).where(UserEmail.user_id == subject_id))
    await db.execute(
        update(User)
        .where(User.id == subject_id)
        .values(
            first_name="Deleted user", last_name="", email="unused@placeholder.invalid"
        )
    )
    await db.commit()
    response = await get(admin, path)
    assert response.status_code == 200, response.text
    profile = response.json()["profile"]
    assert profile["id"] == str(subject_id)
    assert profile["first_name"] == "Deleted user"
    assert profile["email"] is None
    for q in ("student@university.example", "unused@placeholder.invalid"):
        assert (await get(admin, q=q)).json()["items"] == []
    [summary] = (await get(admin, q=str(subject_id))).json()["items"]
    assert summary["email"] is None
