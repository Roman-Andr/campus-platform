"""Confirmation action, stage and participant matrix across all code channels."""

import asyncio
from datetime import timedelta
from typing import Any
from uuid import UUID

import httpx2
import pytest
import time_machine
from sqlalchemy import update

from campus.core import clock
from campus.modules.identity import Role, RoleAssignment, User
from campus.modules.listings import Interaction
from tests.test_confirmation_code import confirm as enter_code
from tests.test_confirmation_code import issue
from tests.test_listings import (
    auth,
    borrower,
    owner,
    places,
    staff,
)
from tests.test_loan import confirm as online_scan
from tests.test_loan import give_back, hand_over, journal, loan, long_lived_test_access
from tests.test_offline_qr import offline_body, offline_scan, register_at
from tests.test_profile import Account, Places
from tests.test_qr import Signer, accepted, register_key, scan, user_id

__all__ = ["auth", "borrower", "long_lived_test_access", "owner", "places", "staff"]

ROUTES = {"loan_handover": "handover", "loan_return": "return"}


async def submit(  # noqa: PLR0913, PLR0917 - contract inputs
    channel: str,
    action: str,
    presenter: Account,
    scanner: Account,
    listing: dict[str, Any],
    interaction: dict[str, Any],
    *,
    signer: Signer,
) -> httpx2.Response:
    if channel == "code":
        issued = await issue(presenter, listing, interaction, action=action)
        if issued.status_code != 200:
            return issued
        return await enter_code(scanner, listing, interaction, issued.json()["code"])
    if channel == "offline":
        body = offline_body(
            signer,
            listing["id"],
            interaction["id"],
            user_id(presenter),
            issued_at=clock.now(),
            action=action,
        )
        return await offline_scan(scanner, listing, interaction, body)
    body = signer.body(listing["id"], interaction["id"], user_id(presenter))
    if action == "complete":
        return await scan(scanner, listing, interaction, body)
    return await online_scan(scanner, ROUTES[action], listing, interaction, body)


def assert_problem(
    response: httpx2.Response, status: int, code: str | None = None
) -> None:
    assert response.status_code == status, response.text
    assert response.headers["content-type"].startswith("application/problem+json")
    assert response.json()["status"] == status
    if code is not None:
        assert response.json()["code"] == code


@pytest.mark.parametrize("channel", ["online", "offline", "code"])
@pytest.mark.parametrize(
    ("kind", "status", "stage", "action", "expected"),
    [
        ("loan", "accepted", None, "complete", None),
        ("loan", "accepted", None, "loan_handover", "issued"),
        ("loan", "accepted", None, "loan_return", "completed"),
        ("loan", "accepted", "issued", "complete", None),
        ("loan", "accepted", "issued", "loan_handover", None),
        ("loan", "accepted", "issued", "loan_return", "completed"),
        ("loan", "cancelled", None, "complete", None),
        ("loan", "cancelled", None, "loan_handover", None),
        ("loan", "cancelled", None, "loan_return", None),
        ("loan", "no_show", "issued", "complete", None),
        ("loan", "no_show", "issued", "loan_handover", None),
        ("loan", "no_show", "issued", "loan_return", None),
        ("loan", "completed", None, "complete", None),
        ("loan", "accepted", "collecting", "complete", None),
        ("loan", "accepted", "collecting", "loan_handover", None),
        ("loan", "accepted", "collecting", "loan_return", None),
        ("giveaway", "accepted", None, "complete", "completed"),
        ("giveaway", "accepted", None, "loan_handover", None),
        ("giveaway", "accepted", None, "loan_return", None),
    ],
)
async def test_confirmation_action_matrix(  # noqa: PLR0913, PLR0917 - test matrix
    owner: Account,
    borrower: Account,
    channel: str,
    kind: str,
    status: str,
    stage: str | None,
    action: str,
    expected: str | None,
) -> None:
    listing, interaction = await (loan if kind == "loan" else accepted)(owner, borrower)
    signer = Signer.generate()
    db = owner.auth.db
    if (status, stage) == ("accepted", "issued"):
        assert (
            await hand_over(owner, borrower, listing, interaction)
        ).status_code == 200
    elif (status, stage) != ("accepted", None):
        await db.execute(
            update(Interaction)
            .where(Interaction.id == UUID(interaction["id"]))
            .values(
                status=status,
                stage=stage,
                **(
                    {
                        "completion_method": "qr",
                        "completed_at": clock.now(),
                        "completion_weight": 1.0,
                    }
                    if status == "completed"
                    else {}
                ),
            )
        )
        await db.commit()
    assert (await register_key(owner, signer)).status_code == 200
    before = await journal(owner, interaction)
    response = await submit(
        channel, action, owner, borrower, listing, interaction, signer=signer
    )
    if expected is None:
        assert_problem(response, 409)
        assert await journal(owner, interaction) == before
        return
    assert response.status_code == 200, response.text
    result = response.json()
    events = await journal(owner, interaction)
    assert len(events) == len(before) + 1
    event = events[-1]
    if expected == "issued":
        assert result["status"] == "accepted"
        assert result["stage"] == "issued"
        assert result["return_due_at"] is not None
        assert event.action == "loan_handed_over"
    else:
        assert result["status"] == "completed"
        assert result["completed"] is True
    assert event.offline_qr is (channel == "offline")
    assert (event.details or {}).get("handover_confirmed_by_return") is (
        True if action == "loan_return" and stage is None else None
    )


@pytest.mark.parametrize("channel", ["online", "offline", "code"])
@pytest.mark.parametrize("parallel", [False, True])
async def test_return_and_handover_converge(
    owner: Account, borrower: Account, channel: str, parallel: bool
) -> None:
    listing, interaction = await loan(owner, borrower)
    if channel == "code":
        # Each participant displays their own independently issued code.
        handover_code = await issue(owner, listing, interaction, action="loan_handover")
        return_code = await issue(borrower, listing, interaction, action="loan_return")
        assert handover_code.status_code == return_code.status_code == 200

        async def handover() -> httpx2.Response:
            return await enter_code(
                borrower, listing, interaction, handover_code.json()["code"]
            )

        async def returned() -> httpx2.Response:
            return await enter_code(
                owner, listing, interaction, return_code.json()["code"]
            )
    else:
        owner_signer, borrower_signer = Signer.generate(), Signer.generate()
        assert (await register_key(owner, owner_signer)).status_code == 200
        assert (await register_key(borrower, borrower_signer)).status_code == 200

        async def handover() -> httpx2.Response:
            return await submit(
                channel,
                "loan_handover",
                owner,
                borrower,
                listing,
                interaction,
                signer=owner_signer,
            )

        async def returned() -> httpx2.Response:
            return await submit(
                channel,
                "loan_return",
                borrower,
                owner,
                listing,
                interaction,
                signer=borrower_signer,
            )

    if parallel:
        returned_response, handover_response = await asyncio.gather(
            returned(), handover()
        )
    else:
        returned_response = await returned()
        handover_response = await handover()

    assert returned_response.status_code == 200, returned_response.text
    assert returned_response.json()["completed"] is True
    events = await journal(owner, interaction)
    returns = [event for event in events if event.action == "loan_returned"]
    handovers = [event for event in events if event.action == "loan_handed_over"]
    assert len(returns) == 1
    assert len(handovers) <= int(parallel)
    assert (returns[0].details or {}).get("handover_confirmed_by_return") is (
        None if handovers else True
    )
    if channel == "offline" and not handovers:
        assert_problem(handover_response, 409, "qr_already_confirmed")
    else:
        assert handover_response.status_code == 200, handover_response.text
        assert handover_response.json()["completed"] is (not handovers)


@pytest.mark.parametrize(
    ("delay", "issued_offset", "problem"),
    [
        (86400, 0, None),
        (86401, 0, "qr_expired"),
        (0, 1, "qr_issued_in_future"),
        (0, -1, "qr_before_acceptance"),
    ],
)
async def test_offline_loan_uses_server_time_bounds(
    owner: Account,
    borrower: Account,
    delay: int,
    issued_offset: int,
    problem: str | None,
) -> None:
    fixed = clock.now()
    signer = Signer.generate()
    await register_at(owner, signer, fixed - timedelta(minutes=1))
    with time_machine.travel(fixed, tick=False):
        listing, interaction = await loan(owner, borrower)
    body = offline_body(
        signer,
        listing["id"],
        interaction["id"],
        user_id(owner),
        issued_at=fixed + timedelta(seconds=issued_offset),
        action="loan_return",
    )
    with time_machine.travel(fixed + timedelta(seconds=delay), tick=False):
        response = await offline_scan(borrower, listing, interaction, body)
    if problem is None:
        assert response.status_code == 200, response.text
        assert response.json()["completed"] is True
    else:
        assert_problem(response, 409, problem)


async def test_six_digit_loan_code_reissue_ttl_and_shared_attempt_budget(
    owner: Account, borrower: Account
) -> None:
    listing, interaction = await loan(owner, borrower)
    fixed = clock.now()
    with time_machine.travel(fixed, tick=False):
        first = await issue(owner, listing, interaction, action="loan_handover")
        second = await issue(owner, listing, interaction, action="loan_return")
        other = await issue(borrower, listing, interaction, action="loan_handover")
        assert first.status_code == second.status_code == other.status_code == 200
        assert second.json()["action"] == "loan_return"
        assert second.json()["attempts_left"] == 5
        replaced = await enter_code(
            borrower, listing, interaction, first.json()["code"]
        )
        assert_problem(replaced, 422, "confirmation_code_invalid")
    with time_machine.travel(fixed + timedelta(seconds=30), tick=False):
        expired = await enter_code(
            borrower, listing, interaction, second.json()["code"]
        )
        assert_problem(expired, 409, "confirmation_code_expired")
        reissued = await issue(borrower, listing, interaction, action="loan_handover")
        assert reissued.json()["attempts_left"] == 4
        wrong = next(
            value
            for value in ("000000", "111111", "222222")
            if value not in {second.json()["code"], reissued.json()["code"]}
        )
        for expected in (422, 422, 422, 429):
            response = await enter_code(owner, listing, interaction, wrong)
            assert_problem(response, expected)
        exhausted = await issue(owner, listing, interaction, action="loan_return")
        assert_problem(exhausted, 429, "confirmation_code_attempts_exceeded")


async def test_six_digit_handover_cannot_advance_an_already_issued_loan(
    owner: Account,
    borrower: Account,
) -> None:
    listing, interaction = await loan(owner, borrower)
    issued = await issue(owner, listing, interaction, action="loan_handover")
    assert issued.status_code == 200
    assert (await hand_over(owner, borrower, listing, interaction)).status_code == 200
    response = await enter_code(borrower, listing, interaction, issued.json()["code"])
    assert_problem(response, 409, "confirmation_code_stage_unavailable")
    assert (await give_back(owner, borrower, listing, interaction)).status_code == 200


@pytest.mark.parametrize("channel", ["online", "offline", "code"])
@pytest.mark.parametrize("action", ["loan_handover", "loan_return"])
@pytest.mark.parametrize("scanner_kind", ["self", "staff", "administrator"])
async def test_loan_confirmation_requires_the_other_participant(  # noqa: PLR0913, PLR0917
    owner: Account,
    borrower: Account,
    staff: Account,
    channel: str,
    action: str,
    scanner_kind: str,
) -> None:
    listing, interaction = await loan(owner, borrower)
    signer = Signer.generate()
    assert (await register_key(owner, signer)).status_code == 200
    if scanner_kind == "administrator":
        staff.auth.db.add(
            RoleAssignment(user_id=user_id(staff), role=Role.ADMINISTRATOR)
        )
        await staff.auth.db.commit()
    scanner = owner if scanner_kind == "self" else staff
    response = await submit(
        channel, action, owner, scanner, listing, interaction, signer=signer
    )
    assert_problem(response, 403)
    if channel == "code" and scanner_kind != "self":
        denied = await issue(staff, listing, interaction, action=action)
        assert_problem(denied, 403, "confirmation_code_not_participant")


@pytest.mark.parametrize("channel", ["online", "offline", "code"])
@pytest.mark.parametrize(
    ("account_type", "role"),
    [
        ("student", None),
        ("employee", None),
        ("alumni", None),
        ("student", Role.HEADMAN),
        ("student", Role.MODERATOR),
        ("student", Role.ADMINISTRATOR),
    ],
)
async def test_existing_loan_confirmation_follows_the_role_matrix(  # noqa: PLR0913, PLR0917
    owner: Account,
    borrower: Account,
    places: Places,
    channel: str,
    account_type: str,
    role: Role | None,
) -> None:
    listing, interaction = await loan(owner, borrower)
    db = borrower.auth.db
    await db.execute(
        update(User)
        .where(User.id == user_id(borrower))
        .values(
            account_type=account_type, course=None if account_type == "employee" else 2
        )
    )
    if role is not None:
        db.add(
            RoleAssignment(
                user_id=user_id(borrower),
                role=role,
                dormitory_id=places.dubki if role == Role.HEADMAN else None,
            )
        )
    await db.commit()
    signer = Signer.generate()
    assert (await register_key(borrower, signer)).status_code == 200

    handover = await submit(
        channel,
        "loan_handover",
        borrower,
        owner,
        listing,
        interaction,
        signer=signer,
    )
    assert handover.status_code == 200, handover.text
    assert handover.json()["stage"] == "issued"
    returned = await submit(
        channel,
        "loan_return",
        borrower,
        owner,
        listing,
        interaction,
        signer=signer,
    )
    assert returned.status_code == 200, returned.text
    assert returned.json()["completed"] is True
