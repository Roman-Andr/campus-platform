"""Exercise time-bank transitions through HTTP against real PostgreSQL."""

import asyncio
from datetime import timedelta
from uuid import UUID, uuid4

import pytest
import time_machine
from sqlalchemy import func, select, update
from sqlalchemy.exc import IntegrityError

from campus.core import clock
from campus.modules.identity import User
from campus.modules.points import PointAccount, PointOperation
from tests.test_account_deletion import run_deletion
from tests.test_identity import Auth
from tests.test_listings import auth, borrower, move, owner, places, request, staff
from tests.test_listings_help import help_request, respond_ok
from tests.test_moderation_admin import assert_problem, call
from tests.test_no_meeting import accepted_online_lesson, confirm
from tests.test_no_show import mark
from tests.test_profile import Account

__all__ = ["auth", "borrower", "owner", "places", "staff"]


@pytest.fixture(autouse=True)
def allow_time_travel(auth: Auth) -> None:
    auth.settings = auth.settings.model_copy(
        update={"access_token_ttl": timedelta(days=7)}
    )
    auth.app.state.settings = auth.settings


def user_id(account: Account) -> UUID:
    return UUID(account.tokens["user"]["id"])


async def assert_account(account: Account, *, balance: float, reserved: float) -> None:
    response = await call(account, "GET", "/me/points")
    assert response.status_code == 200, response.text
    assert response.json() == {
        "balance": balance,
        "reserved": reserved,
        "available": balance - reserved,
    }
    await assert_ledger(account, balance=balance, reserved=reserved)


async def assert_ledger(account: Account, *, balance: float, reserved: float) -> None:
    db = account.auth.db
    await db.rollback()
    row = await db.get_one(PointAccount, user_id(account), populate_existing=True)
    totals = (
        await db.execute(
            select(
                func.sum(PointOperation.balance_delta),
                func.sum(PointOperation.reserved_delta),
                func.count(),
            ).where(PointOperation.user_id == row.user_id)
        )
    ).one()
    assert tuple(totals) == (row.balance_units, row.reserved_units, row.version)
    assert (row.balance_units, row.reserved_units) == (balance * 2, reserved * 2)


async def test_parallel_selection_obeys_shared_floor(
    owner: Account,
    borrower: Account,
    staff: Account,
) -> None:
    first = await help_request(owner, points_duration_minutes=360)
    second = await help_request(
        owner, audience="community", points_duration_minutes=360
    )
    a = await respond_ok(borrower, first)
    b = await respond_ok(staff, second)
    assert_problem(await move(borrower, first, a, "accepted"), 403, "listing_forbidden")
    answers = await asyncio.gather(
        move(owner, first, a, "accepted"),
        move(owner, second, b, "accepted"),
    )
    assert sorted(answer.status_code for answer in answers) == [200, 409]
    denied = next(answer for answer in answers if answer.status_code == 409)
    assert_problem(denied, 409, "insufficient_points")
    await assert_account(owner, balance=3, reserved=6)
    db = owner.auth.db
    with pytest.raises(IntegrityError):
        async with db.begin_nested():
            await db.execute(
                update(PointAccount)
                .where(PointAccount.user_id == user_id(owner))
                .values(reserved_units=13)
            )

    index = 0 if answers[0].status_code == 200 else 1
    listing, interaction = [(first, a), (second, b)][index]
    participant = [borrower, staff][index]
    assert (
        await move(participant, listing, interaction, "cancelled")
    ).status_code == 200
    await assert_account(owner, balance=3, reserved=0)
    remaining_listing, remaining_interaction = [(first, a), (second, b)][1 - index]
    assert (
        await move(owner, remaining_listing, remaining_interaction, "accepted")
    ).status_code == 200
    await assert_account(owner, balance=3, reserved=6)


async def test_help_replay_release_and_private_pagination(
    owner: Account,
    borrower: Account,
) -> None:
    listing = await help_request(owner, points_duration_minutes=30)
    response = await respond_ok(borrower, listing)
    path = f"/{listing['id']}/interactions/{response['id']}/transition"
    key = str(uuid4())
    answers = await asyncio.gather(
        *(
            request(owner, "POST", path, {"status": "accepted"}, key=key)
            for _ in range(2)
        )
    )
    assert [answer.status_code for answer in answers] == [200, 200]
    assert (
        sum(answer.headers.get("Idempotent-Replayed") == "true" for answer in answers)
        == 1
    )
    await assert_account(owner, balance=3, reserved=0.5)
    await assert_account(borrower, balance=3, reserved=0)
    cancelled = await request(
        owner, "POST", f"/{listing['id']}/cancel", {"reason": "Fixed"}
    )
    assert cancelled.status_code == 200, cancelled.text
    await assert_account(owner, balance=3, reserved=0)

    first = await call(owner, "GET", "/me/points/operations?size=1")
    assert first.status_code == 200
    page = first.json()
    assert [(op["kind"], op["reserved_delta"]) for op in page["items"]] == [
        ("release", -1)
    ]
    continuation = f"/me/points/operations?cursor={page['next_page']}"
    assert [
        op["kind"] for op in (await call(owner, "GET", continuation)).json()["items"]
    ] == [
        "reserve",
        "start",
    ]
    assert_problem(await call(borrower, "GET", continuation), 400, "invalid_cursor")
    other = await call(borrower, "GET", "/me/points/operations")
    assert [op["kind"] for op in other.json()["items"]] == ["start"]
    unsigned = await owner.auth.client.get("/api/v1/me/points")
    assert_problem(unsigned, 401, "unauthorized")


@pytest.mark.parametrize("direction", ["teach", "learn"])
async def test_lesson_transfers_frozen_price_once(
    owner: Account,
    borrower: Account,
    direction: str,
) -> None:
    listing, lesson, _ = await accepted_online_lesson(
        owner,
        borrower,
        direction=direction,
        points_duration_minutes=90,
    )
    payer, recipient = (borrower, owner) if direction == "teach" else (owner, borrower)
    await assert_account(payer, balance=3, reserved=1.5)
    await assert_account(recipient, balance=3, reserved=0)
    path = f"/{listing['id']}"
    latest = (await request(owner, "GET", path)).json()
    edit = {k: latest[k] for k in ("title", "description", "version", "category_id")}
    assert_problem(
        await request(borrower, "PATCH", path, {**edit, "points_duration_minutes": 0}),
        403,
        "listing_forbidden",
    )
    updated = await request(
        owner, "PATCH", path, {**edit, "points_duration_minutes": 0}
    )
    assert updated.status_code == 200, updated.text
    assert updated.json()["points_duration_minutes"] is None
    replies = await asyncio.gather(
        confirm(payer, listing, lesson),
        confirm(recipient, listing, lesson),
    )
    assert [reply.status_code for reply in replies] == [200, 200]
    assert any(reply.json()["status"] == "completed" for reply in replies)
    await assert_account(payer, balance=1.5, reserved=0)
    await assert_account(recipient, balance=4.5, reserved=0)


async def test_no_show_releases_lesson_hold(
    owner: Account,
    borrower: Account,
) -> None:
    listing, interaction, at = await accepted_online_lesson(
        owner,
        borrower,
        points_duration_minutes=60,
    )
    with time_machine.travel(at + timedelta(hours=25), tick=False):
        result = await mark(owner, listing, interaction, "They did not join")
        assert result.status_code == 200, result.text
        assert result.json()["status"] == "no_show"
        await assert_account(borrower, balance=3, reserved=0)
        await assert_account(owner, balance=3, reserved=0)


async def test_deletion_releases_holds_on_both_sides(
    owner: Account,
    borrower: Account,
) -> None:
    listing = await help_request(owner, points_duration_minutes=60)
    request_row = await respond_ok(borrower, listing)
    assert (await move(owner, listing, request_row, "accepted")).status_code == 200
    await accepted_online_lesson(owner, borrower, points_duration_minutes=30)
    await assert_account(owner, balance=3, reserved=1)
    await assert_account(borrower, balance=3, reserved=0.5)

    scheduled = await call(owner, "POST", "/me/account-deletion")
    assert scheduled.status_code == 200, scheduled.text
    await owner.auth.db.rollback()
    await owner.auth.db.execute(
        update(User)
        .where(User.id == user_id(owner))
        .values(deletion_due_at=clock.now())
    )
    await owner.auth.db.commit()
    assert await run_deletion(owner.auth) == 1
    assert await run_deletion(owner.auth) == 0
    await assert_ledger(owner, balance=0, reserved=0)
    await assert_account(borrower, balance=3, reserved=0)
    deleted_operations = await owner.auth.db.scalars(
        select(PointOperation.kind)
        .where(PointOperation.user_id == user_id(owner))
        .order_by(PointOperation.id)
    )
    assert list(deleted_operations) == ["start", "reserve", "release", "delete"]
