"""Ride-specific integration with the shared signup and attendance workflows."""

import asyncio
from datetime import datetime, timedelta
from typing import Any

import pytest
import time_machine
from httpx2 import Response
from sqlalchemy import update

from campus.core import clock
from campus.modules.identity import User
from campus.modules.listings import AttendanceMode
from tests.test_chat_groups import group_of, history
from tests.test_event_attendance import (
    attendance_list,
    check_in,
    issue_code,
    issue_qr,
    remove,
    scan,
    set_mode,
    user_id,
)
from tests.test_events_signup import signup
from tests.test_listing_waitlist import (
    deadlines,
    long_lived_test_access,
    my_entry,
    notifications,
    offer,
    queuer,
)
from tests.test_listings import auth, borrower, move, owner, places, request
from tests.test_no_show import event_state
from tests.test_profile import Account, Places

__all__ = ["auth", "borrower", "long_lived_test_access", "owner", "places"]


async def publish(account: Account, departure: datetime, **overrides: Any) -> Response:
    category = (await request(account, "GET", "/categories")).json()["items"][0]["id"]
    return await request(
        account,
        "POST",
        "/rides",
        {
            "category_id": category,
            "title": "Ride to the station",
            "description": "Leaving from the campus gate",
            "starts_at": departure.isoformat(),
            "location": "Campus gate",
            "destination": " Central station ",
            "capacity": 1,
            **overrides,
        },
    )


async def ride(
    account: Account, departure: datetime, **overrides: Any
) -> dict[str, Any]:
    reply = await publish(account, departure, **overrides)
    assert reply.status_code == 201, reply.text
    result: dict[str, Any] = reply.json()
    return result


async def test_ride_publication_and_feed(owner: Account, borrower: Account) -> None:
    now = clock.now()
    start = now + timedelta(hours=2)
    invalid: list[tuple[datetime, dict[str, Any]]] = [
        (now, {}),
        (start, {"destination": " "}),
        (start, {"location": " "}),
        (start, {"capacity": 0}),
        (start, {"cost": 5}),
    ]
    for time, changes in invalid:
        rejected = await publish(owner, time, **changes)
        assert rejected.status_code == 422
        assert rejected.headers["content-type"].startswith("application/problem+json")
    listing = await ride(owner, start)
    assert listing["kind"] == "ride"
    assert listing["ride_destination"] == "Central station"
    assert datetime.fromisoformat(listing["event_starts_at"]) == start
    assert datetime.fromisoformat(listing["event_ends_at"]) == start + timedelta(
        minutes=30
    )
    feed = (await request(borrower, "GET", "?kind=ride")).json()
    assert [row["id"] for row in feed["items"]] == [listing["id"]]
    assert (await signup(owner, listing)).status_code == 403

    edit = {
        "version": listing["version"],
        "starts_at": start.isoformat(),
        "location": "North gate",
        "destination": "Airport",
        "capacity": 2,
    }
    path = f"/{listing['id']}/ride"
    assert (await request(borrower, "PATCH", path, edit)).status_code == 403
    updated = await request(owner, "PATCH", path, edit)
    assert updated.status_code == 200, updated.text
    assert updated.json()["ride_destination"] == "Airport"
    assert (await request(owner, "PATCH", path, edit)).status_code == 409


@pytest.mark.parametrize(
    ("account_type", "audience", "status"),
    [
        ("student", "students", 200),
        ("employee", "students", 403),
        ("employee", "community", 200),
        ("former_employee", "community", 403),
    ],
)
async def test_ride_signup_respects_audience(
    owner: Account, borrower: Account, account_type: str, audience: str, status: int
) -> None:
    listing = await ride(owner, clock.now() + timedelta(hours=2), audience=audience)
    await owner.auth.db.execute(
        update(User)
        .where(User.id == user_id(borrower))
        .values(account_type=account_type)
    )
    await owner.auth.db.commit()
    assert (await signup(borrower, listing)).status_code == status


async def test_atomic_signup_offer_and_chat(
    owner: Account, borrower: Account, places: Places
) -> None:
    other = await queuer(owner.auth, places, 1)
    listing = await ride(owner, clock.now() + timedelta(days=2))
    accounts = [borrower, other]
    replies = await asyncio.gather(
        *(signup(account, listing, queue=True) for account in accounts)
    )
    assert all(reply.status_code == 200 for reply in replies)
    registered, queued = sorted(
        zip(accounts, (reply.json() for reply in replies), strict=True),
        key=lambda entry: entry[1]["result"],
        reverse=True,
    )
    participant, accepted = registered
    waiter, waiting = queued
    assert accepted["result"] == "registered"
    assert waiting["result"] == "queued"
    interaction = accepted["interaction"]
    chat = await group_of(owner, listing)
    assert (await group_of(participant, listing))["id"] == chat["id"]
    assert (await history(waiter, chat["id"])).status_code == 404

    for account, status in [(owner, 403), (waiter, 403)]:
        assert (
            await move(account, listing, interaction, "cancelled")
        ).status_code == status
    for target in ("accepted", "rejected", "completed", "no_show"):
        assert (await move(participant, listing, interaction, target)).status_code in (
            403,
            409,
        )

    async def cancel() -> Response:
        return await request(
            participant,
            "POST",
            f"/{listing['id']}/interactions/{interaction['id']}/cancel",
        )

    response = await cancel()
    assert response.status_code == 200, response.text
    assert not response.json()["late_cancelled"]
    assert (await cancel()).status_code == 409
    assert (await history(participant, chat["id"])).status_code == 404
    assert (await my_entry(waiter, listing)).json()["status"] == "offered"
    claimed = await offer(waiter, listing, "accept")
    assert claimed.status_code == 201, claimed.text
    assert (await group_of(waiter, listing))["id"] == chat["id"]


async def test_place_opens_one_hour_before_departure(
    owner: Account, borrower: Account, places: Places
) -> None:
    now = clock.now()
    departure = now + timedelta(days=2)
    waiter, newcomer = [await queuer(owner.auth, places, i) for i in range(2)]
    with time_machine.travel(now, tick=False):
        listing = await ride(owner, departure)
        interaction = (await signup(borrower, listing)).json()["interaction"]
        assert (await signup(waiter, listing, queue=True)).json()["result"] == "queued"
    with time_machine.travel(departure - timedelta(hours=1), tick=False):
        released = await move(borrower, listing, interaction, "cancelled")
        assert released.status_code == 200, released.text
        assert released.json()["late_cancelled"]
        assert (await my_entry(waiter, listing)).json()["status"] == "waiting"
        assert any(
            message.payload["type"] == "listing.waitlist_open"
            and str(user_id(waiter)) in message.payload["recipients"]
            for message in await notifications(owner)
        )
        assert (await signup(newcomer, listing)).json()["result"] == "registered"
    with time_machine.travel(departure, tick=False):
        assert (await signup(waiter, listing)).status_code == 409


@pytest.mark.parametrize("mode", [AttendanceMode.SELF, AttendanceMode.SCAN])
async def test_check_in_and_no_show_use_departure(
    owner: Account, borrower: Account, places: Places, mode: AttendanceMode
) -> None:
    now = clock.now()
    departure = now + timedelta(hours=2)
    margin = timedelta(minutes=30)
    missing, outsider = [await queuer(owner.auth, places, i) for i in range(2)]
    with time_machine.travel(now, tick=False):
        listing = await ride(owner, departure, capacity=2)
        assert (await signup(borrower, listing)).json()["result"] == "registered"
        assert (await signup(missing, listing)).json()["result"] == "registered"
        assert (await set_mode(owner, listing, mode)).status_code == 200
    with time_machine.travel(departure - margin - timedelta(seconds=1), tick=False):
        response = (
            await issue_qr(owner, listing)
            if mode == AttendanceMode.SELF
            else await issue_code(borrower, listing)
        )
        assert response.status_code == 409
    with time_machine.travel(departure - margin, tick=False):
        for account in (borrower, outsider):
            assert (await set_mode(account, listing, mode)).status_code == 403
            assert (await attendance_list(account, listing)).status_code == 403
            assert (
                await remove(account, listing, user_id(borrower))
            ).status_code == 403
        if mode == AttendanceMode.SELF:
            qr = await issue_qr(owner, listing)
            assert qr.status_code == 200, qr.text
            assert (await issue_qr(borrower, listing)).status_code == 403
            assert (
                await check_in(outsider, listing, qr.json()["code"])
            ).status_code == 403
        else:
            assert (await issue_code(borrower, listing)).status_code == 200
            assert (await issue_code(outsider, listing)).status_code == 403
    with time_machine.travel(departure + margin, tick=False):
        if mode == AttendanceMode.SELF:
            code = (await issue_qr(owner, listing)).json()["code"]
            marked = await check_in(borrower, listing, code)
        else:
            code = (await issue_code(borrower, listing)).json()["code"]
            assert (await scan(outsider, listing, code)).status_code == 403
            marked = await scan(owner, listing, code)
        assert marked.status_code == 200, marked.text
        assert (await attendance_list(owner, listing)).status_code == 200
    with time_machine.travel(departure + margin + timedelta(seconds=1), tick=False):
        response = (
            await check_in(missing, listing, code)
            if mode == AttendanceMode.SELF
            else await issue_code(missing, listing)
        )
        assert response.status_code == 409
    with time_machine.travel(departure + timedelta(hours=24, seconds=-1), tick=False):
        await deadlines(owner)
        assert (await event_state(owner, listing)).json()["participant_marks"] == []
    with time_machine.travel(departure + timedelta(hours=24), tick=False):
        await deadlines(owner)
        assert (await event_state(outsider, listing)).status_code == 403
        marks = (await event_state(owner, listing)).json()["participant_marks"]
        assert [mark["subject_id"] for mark in marks] == [str(user_id(missing))]
