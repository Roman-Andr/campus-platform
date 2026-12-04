"""Exercise time-bank transitions through HTTP against real PostgreSQL."""

import asyncio
from datetime import UTC, datetime, timedelta
from typing import Any
from uuid import UUID, uuid4

import pytest
import time_machine
from sqlalchemy import func, select, update
from sqlalchemy.exc import IntegrityError

from campus.core import clock
from campus.modules.identity import Role, User
from campus.modules.moderation import DisputeAction, DisputeKind
from campus.modules.points import PointAccount, PointOperation
from tests.test_account_deletion import run_deletion
from tests.test_disputes import (
    ADMIN,
    DISPUTES,
    administrator,
    api_request,
    grant,
    moderator,
    new_student,
    open_case,
)
from tests.test_identity import Auth
from tests.test_listings import auth, borrower, move, owner, places, request, staff
from tests.test_listings_help import help_request, respond_ok
from tests.test_moderation_admin import assert_problem, call
from tests.test_no_meeting import accepted_online_lesson, confirm, interaction_events
from tests.test_no_show import mark
from tests.test_profile import Account, Places
from tests.test_qr import Signer, register_key, scan

__all__ = ["administrator", "auth", "borrower", "moderator", "owner", "places", "staff"]


@pytest.fixture(autouse=True)
def allow_time_travel(auth: Auth) -> None:
    auth.settings = auth.settings.model_copy(
        update={
            "access_token_ttl": timedelta(days=14),
            "panel_session_ttl": timedelta(days=14),
            "panel_session_idle_timeout": timedelta(days=14),
        }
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


async def accepted_paid_help(
    payer: Account, recipient: Account, minutes: int
) -> tuple[dict[str, Any], dict[str, Any]]:
    listing = await help_request(
        payer, audience="community", points_duration_minutes=minutes
    )
    interaction = await respond_ok(recipient, listing)
    accepted = await move(payer, listing, interaction, "accepted")
    assert accepted.status_code == 200, accepted.text
    return listing, accepted.json()


async def complete_paid_help(
    payer: Account, recipient: Account, minutes: int
) -> tuple[dict[str, Any], dict[str, Any]]:
    listing, interaction = await accepted_paid_help(payer, recipient, minutes)
    first = await confirm(payer, listing, interaction)
    assert first.status_code == 200, first.text
    second = await confirm(recipient, listing, interaction)
    assert second.status_code == 200, second.text
    assert second.json()["status"] == "completed"
    return listing, interaction


async def assert_capped(
    account: Account,
    subject: tuple[dict[str, Any], dict[str, Any]],
    reserved: int,
    credited: int,
) -> None:
    timeline = await interaction_events(account, *subject)
    limited = [event for event in timeline if event["action"] == "points_monthly_limit"]
    assert len(limited) == 1
    assert limited[0]["status"] == "completed"
    assert limited[0]["reason"] == "points_monthly_limit"
    assert limited[0]["details"] == {
        "reserved_units": reserved,
        "credited_units": credited,
    }


async def test_unordered_pair_cap_resets_at_campus_midnight(
    auth: Auth, places: Places
) -> None:
    # Midnight in Moscow falls three hours before the UTC month starts.
    before = datetime(2027, 1, 31, 20, 59, tzinfo=UTC)
    with time_machine.travel(before, tick=False) as traveler:
        payer = await new_student(auth, places, 1)
        recipient = await new_student(auth, places, 2)
        await complete_paid_help(payer, recipient, 90)
        await assert_account(recipient, balance=4.5, reserved=0)
        partial = await complete_paid_help(recipient, payer, 90)
        await assert_capped(payer, partial, reserved=3, credited=1)
        zero = await complete_paid_help(payer, recipient, 60)
        await assert_capped(payer, zero, reserved=2, credited=0)
        assert (await points_eligibility(payer, zero)).json() == {"closes_at": None}
        await assert_account(payer, balance=2, reserved=0)
        await assert_account(recipient, balance=4, reserved=0)

        traveler.shift(timedelta(minutes=1))
        await complete_paid_help(payer, recipient, 90)
        await assert_account(payer, balance=0.5, reserved=0)
        await assert_account(recipient, balance=5.5, reserved=0)


async def test_parallel_no_meeting_completions_share_pair_cap(
    owner: Account, borrower: Account
) -> None:
    subjects = [await accepted_paid_help(owner, borrower, 90) for _ in range(2)]
    for subject in subjects:
        reply = await confirm(owner, *subject)
        assert reply.status_code == 200, reply.text
    replies = await asyncio.gather(
        *(confirm(borrower, *subject) for subject in subjects)
    )
    assert [reply.status_code for reply in replies] == [200, 200]
    assert all(reply.json()["status"] == "completed" for reply in replies)
    await assert_account(owner, balance=1, reserved=0)
    await assert_account(borrower, balance=5, reserved=0)


async def test_recipient_cap_across_pairs_and_qr_exemption(
    auth: Auth, borrower: Account, owner: Account, places: Places
) -> None:
    await complete_paid_help(owner, borrower, 120)
    for index, minutes in enumerate((120, 90, 60)):
        payer = await new_student(auth, places, index)
        subject = await complete_paid_help(payer, borrower, minutes)
    await assert_capped(borrower, subject, reserved=2, credited=1)
    await assert_account(borrower, balance=9, reserved=0)

    listing, interaction = await accepted_paid_help(owner, borrower, 90)
    signer = Signer.generate()
    assert (await register_key(owner, signer)).status_code == 200
    reply = await scan(
        borrower,
        listing,
        interaction,
        signer.body(listing["id"], interaction["id"], user_id(owner)),
    )
    assert reply.status_code == 200, reply.text
    assert reply.json()["completion_method"] == "qr"
    await assert_account(borrower, balance=10.5, reserved=0)
    assert (await points_eligibility(borrower, (listing, interaction))).json()[
        "closes_at"
    ]


async def points_eligibility(
    account: Account,
    subject: tuple[dict[str, Any], dict[str, Any]],
) -> Any:
    listing, interaction = subject
    return await api_request(
        account,
        "GET",
        f"{DISPUTES}/points-eligibility?listing_id={listing['id']}"
        f"&interaction_id={interaction['id']}",
    )


@pytest.mark.parametrize(
    ("action", "requested", "refunded"),
    [("keep", None, 0), ("reduce_points", 1, 1), ("cancel_points", None, 4)],
)
async def test_points_dispute_decisions(  # noqa: PLR0913, PLR0917 - fixtures and cases
    owner: Account,
    borrower: Account,
    moderator: Account,
    action: str,
    requested: int | None,
    refunded: int,
) -> None:
    subject = await complete_paid_help(owner, borrower, 120)
    opened = await open_case(borrower, DisputeKind.POINTS, *subject)
    assert opened.status_code == 201, opened.text
    case = opened.json()
    duplicate = await open_case(owner, DisputeKind.POINTS, *subject)
    assert duplicate.status_code == 200, duplicate.text
    assert duplicate.json()["id"] == case["id"]
    assert (await points_eligibility(owner, subject)).json() == {"closes_at": None}
    path = f"{ADMIN}/{case['id']}/decision"
    payload = {
        "version": case["version"],
        "action": action,
        "reason": "Reviewed the work",
        **({"reduction_units": requested} if requested else {}),
    }
    key = str(uuid4())
    replies = await asyncio.gather(
        *(api_request(moderator, "POST", path, payload, key=key) for _ in range(2))
    )
    assert [reply.status_code for reply in replies] == [200, 200]
    decision = replies[0].json()
    assert decision["action"] == action
    assert decision["points_transfer_units"] == 4
    event = next(
        event for event in decision["history"] if event["action"] == "dispute_resolved"
    )
    assert event["details"]["refunded_units"] == refunded
    assert event["reason"] == "Reviewed the work"
    assert_problem(
        await open_case(owner, DisputeKind.POINTS, *subject), 409, "dispute_closed"
    )
    await assert_account(owner, balance=1 + refunded / 2, reserved=0)
    await assert_account(borrower, balance=5 - refunded / 2, reserved=0)
    response = await call(borrower, "GET", "/me/points/operations")
    assert [
        entry["balance_delta"]
        for entry in response.json()["items"]
        if entry["kind"] == "compensation"
    ] == ([-refunded] if refunded else [])
    # Historical gross credits still consume the cap after a refund.
    zero = await complete_paid_help(owner, borrower, 30)
    await assert_capped(owner, zero, reserved=1, credited=0)


@pytest.mark.parametrize("held_minutes", [450, 480])
async def test_refund_respects_recipient_available_balance(
    owner: Account, borrower: Account, administrator: Account, held_minutes: int
) -> None:
    subject = await complete_paid_help(owner, borrower, 120)
    await accepted_paid_help(borrower, owner, 360)
    await accepted_paid_help(borrower, owner, held_minutes - 360)
    opened = await open_case(owner, DisputeKind.POINTS, *subject)
    assert opened.status_code == 201, opened.text
    case = opened.json()
    reply = await api_request(
        administrator,
        "POST",
        f"{ADMIN}/{case['id']}/decision",
        {"version": case["version"], "action": "cancel_points", "reason": "Adjust"},
    )
    assert reply.status_code == 200, reply.text
    event = next(
        event
        for event in reply.json()["history"]
        if event["action"] == "dispute_resolved"
    )
    assert event["details"]["requested_units"] == 4
    assert event["details"]["refunded_units"] == (480 - held_minutes) // 30
    assert event["details"]["limit"] == "points_balance_floor"
    await assert_account(
        borrower, balance=held_minutes / 60 - 3, reserved=held_minutes / 60
    )


async def test_points_dispute_window(owner: Account, borrower: Account) -> None:
    with time_machine.travel(clock.now(), tick=False) as traveler:
        subject = await complete_paid_help(owner, borrower, 60)
        deadline = clock.now() + timedelta(days=7)
        result = await points_eligibility(owner, subject)
        assert result.status_code == 200, result.text
        assert datetime.fromisoformat(result.json()["closes_at"]) == deadline
        traveler.move_to(deadline + timedelta(microseconds=1))
        assert (await points_eligibility(owner, subject)).json() == {"closes_at": None}
        assert_problem(
            await open_case(borrower, DisputeKind.POINTS, *subject),
            409,
            "dispute_closed",
        )


async def test_points_dispute_permissions_and_invalid_actions(
    owner: Account,
    borrower: Account,
    moderator: Account,
    staff: Account,
    places: Places,
) -> None:
    await grant(staff, Role.HEADMAN, places)
    subject = await complete_paid_help(owner, borrower, 60)
    for outsider in (staff, moderator):
        assert_problem(
            await open_case(outsider, DisputeKind.POINTS, *subject),
            403,
            "dispute_forbidden",
        )
        assert_problem(
            await points_eligibility(outsider, subject), 403, "dispute_forbidden"
        )
    opened = await open_case(owner, DisputeKind.POINTS, *subject)
    assert opened.status_code == 201, opened.text
    path = f"{ADMIN}/{opened.json()['id']}/decision"
    payload = {"version": 1, "reason": "Reviewed", "action": DisputeAction.KEEP.value}
    for denied in (owner, borrower, staff):
        assert (await api_request(denied, "POST", path, payload)).status_code == 403
    for invalid in (
        {"action": "confirm_payment"},
        {"action": "reduce_points"},
        {"action": "reduce_points", "reduction_units": 3},
        {"action": "cancel_points", "reduction_units": 1},
    ):
        assert_problem(
            await api_request(moderator, "POST", path, {**payload, **invalid}),
            422,
            "dispute_action_invalid",
        )
    await assert_account(owner, balance=2, reserved=0)
    await assert_account(borrower, balance=4, reserved=0)
