"""Resource booking acceptance with ASGI requests and PostgreSQL transactions."""

import asyncio
from datetime import UTC, datetime, time, timedelta
from typing import Any
from uuid import UUID, uuid4
from zoneinfo import ZoneInfo

import httpx2
import pytest
import time_machine
from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncEngine

from campus.core import clock
from campus.core.db import create_session_factory
from campus.core.deadlines import process_due_deadlines
from campus.core.outbox import OutboxMessage
from campus.modules.booking import BookedSlot, Booking, QueueEvent
from campus.modules.identity import Role, RoleAssignment, User
from tests.affiliation_helpers import account_id, confirm_areas
from tests.test_assistant import allow_actions, dialogue, resolve, script
from tests.test_identity import Auth
from tests.test_listings import auth, borrower, owner, places, staff
from tests.test_profile import Account, Places, moscow_profile

__all__ = ["auth", "borrower", "owner", "places", "staff"]


@pytest.fixture(autouse=True)
def booking_clock(auth: Auth) -> None:
    auth.settings = auth.settings.model_copy(
        update={"access_token_ttl": timedelta(days=2)}
    )
    auth.app.state.settings = auth.settings


async def call(
    account: Account,
    method: str,
    path: str,
    body: dict[str, Any] | None = None,
    *,
    key: str | None = None,
) -> httpx2.Response:
    return await account.auth.client.request(
        method,
        f"/api/v1{path}",
        json=body,
        headers={
            **account.headers,
            "Accept-Language": "en",
            "Idempotency-Key": key or str(uuid4()),
        },
    )


def settings(places: Places, **changes: Any) -> dict[str, Any]:
    return {
        "city_id": str(places.moscow),
        "name_ru": "Переговорная",
        "name_en": "Meeting room",
        "hours": [
            {"weekday": weekday, "opens": 480, "closes": 1080} for weekday in range(7)
        ],
        "slot_minutes": 30,
        "consecutive_limit": 2,
        "daily_limit": 3,
        **changes,
    }


async def set_role(
    account: Account, role: Role, *, dormitory: UUID | None = None
) -> None:
    account.auth.db.add(
        RoleAssignment(user_id=account_id(account), role=role, dormitory_id=dormitory)
    )
    await account.auth.db.commit()


@pytest.fixture
async def resource(owner: Account, places: Places) -> str:
    await set_role(owner, Role.ADMINISTRATOR)
    response = await call(owner, "POST", "/resources", settings(places))
    assert response.status_code == 201, response.text
    return f"/resources/{response.json()['id']}"


@pytest.fixture
def start() -> datetime:
    zone = ZoneInfo("Europe/Moscow")
    tomorrow = clock.now().astimezone(zone).date() + timedelta(days=1)
    return datetime.combine(tomorrow, time(10), zone).astimezone(UTC)


async def book(
    account: Account,
    resource: str,
    start: datetime,
    count: int = 1,
    *,
    key: str | None = None,
) -> httpx2.Response:
    return await call(
        account,
        "POST",
        f"{resource}/bookings",
        {
            "starts_at": start.isoformat(),
            "slot_count": count,
        },
        key=key,
    )


async def cancel(account: Account, response: httpx2.Response) -> httpx2.Response:
    return await call(
        account, "POST", f"/me/resource-bookings/{response.json()['id']}/cancel"
    )


async def join(account: Account, resource: str, start: datetime) -> httpx2.Response:
    return await call(
        account, "POST", f"{resource}/slot-queue", {"starts_at": start.isoformat()}
    )


async def respond(
    account: Account,
    resource: str,
    start: datetime,
    entry: httpx2.Response,
    decision: str,
) -> httpx2.Response:
    return await call(
        account,
        "POST",
        f"{resource}/slot-queue/reply",
        {
            "starts_at": start.isoformat(),
            "entry_id": entry.json()["id"],
            "decision": decision,
        },
    )


async def row_for(account: Account, resource: str, start: datetime) -> dict[str, Any]:
    day = start.astimezone(ZoneInfo("Europe/Moscow")).date()
    response = await call(account, "GET", f"{resource}/slots?day={day}")
    assert response.status_code == 200, response.text
    return next(
        row
        for row in response.json()["slots"]
        if datetime.fromisoformat(row["starts_at"]) == start
    )


async def drain_deadlines(auth: Auth) -> None:
    assert isinstance(auth.db.bind, AsyncEngine)
    await process_due_deadlines(create_session_factory(auth.db.bind), auth.settings)


async def third_account(auth: Auth, places: Places) -> Account:
    account = Account(auth, await auth.login(email="booking-third@university.example"))
    assert (await account.put(moscow_profile(places))).status_code == 200
    return account


async def test_two_parallel_bookings_and_idempotency(
    auth: Auth, owner: Account, borrower: Account, resource: str, start: datetime
) -> None:
    key = str(uuid4())
    owner_response, borrower_response = await asyncio.gather(
        book(owner, resource, start, key=key),
        book(borrower, resource, start, key=key),
    )
    assert sorted([owner_response.status_code, borrower_response.status_code]) == [
        201,
        409,
    ]
    winner, success, conflict = (
        (owner, owner_response, borrower_response)
        if owner_response.status_code == 201
        else (borrower, borrower_response, owner_response)
    )
    assert conflict.headers["content-type"] == "application/problem+json"
    assert conflict.json()["code"] == "booking_slot_busy"
    assert "waitlist" in conflict.json()["detail"]
    replay = await book(winner, resource, start, key=key)
    assert replay.headers["Idempotent-Replayed"] == "true"
    assert replay.json() == success.json()
    assert await auth.db.scalar(select(func.count()).select_from(BookedSlot)) == 1


async def test_multislot_is_atomic_and_owner_cancels_entire_group(
    owner: Account, borrower: Account, resource: str, start: datetime
) -> None:
    second = start + timedelta(minutes=30)
    occupying = await book(owner, resource, second)
    assert occupying.status_code == 201
    assert (await book(borrower, resource, start, 2)).status_code == 409
    assert (await row_for(borrower, resource, start))["available"]
    assert (await cancel(borrower, occupying)).status_code == 404
    assert (await call(borrower, "GET", "/me/resource-bookings")).json() == {
        "items": []
    }
    assert (await cancel(owner, occupying)).status_code == 200

    group = await book(borrower, resource, start, 2)
    assert group.status_code == 201
    assert group.json()["slot_count"] == 2
    assert not (await row_for(owner, resource, start))["available"]
    cancelled, repeated = await asyncio.gather(
        cancel(borrower, group), cancel(borrower, group)
    )
    assert cancelled.status_code == repeated.status_code == 200
    assert cancelled.json()["cancelled_at"] == repeated.json()["cancelled_at"]
    assert (await row_for(owner, resource, start))["available"]
    assert (await row_for(owner, resource, second))["available"]


async def test_opening_hours_grid_and_parallel_personal_limit(
    owner: Account, resource: str, start: datetime
) -> None:
    for time_ in [start - timedelta(hours=3), start + timedelta(minutes=5)]:
        assert (await book(owner, resource, time_)).json()[
            "code"
        ] == "booking_invalid_slot"
    assert (await book(owner, resource, start, 3)).json()[
        "code"
    ] == "booking_slot_limit"
    assert (await book(owner, resource, start, 2)).status_code == 201
    assert (await book(owner, resource, start + timedelta(hours=1))).json()[
        "code"
    ] == "booking_slot_limit"
    parallel = await asyncio.gather(
        book(owner, resource, start + timedelta(hours=2)),
        book(owner, resource, start + timedelta(hours=3)),
    )
    assert sorted(response.status_code for response in parallel) == [201, 409]
    assert (
        next(r for r in parallel if r.status_code == 409).json()["code"]
        == "booking_slot_limit"
    )


@pytest.mark.parametrize(
    ("kind", "role", "can_book", "can_manage"),
    [
        ("student", None, True, False),
        ("employee", None, False, False),
        ("alumni", None, False, False),
        ("student", Role.HEADMAN, True, True),
        ("student", Role.MODERATOR, True, False),
        ("student", Role.ADMINISTRATOR, True, True),
    ],
)
async def test_area_role_matrix(  # noqa: PLR0913, PLR0917 - role matrix
    borrower: Account,
    owner: Account,
    places: Places,
    start: datetime,
    kind: str,
    role: Role | None,
    can_book: bool,
    can_manage: bool,
) -> None:
    await set_role(owner, Role.ADMINISTRATOR)
    await confirm_areas(borrower)
    await borrower.auth.db.execute(
        update(User).where(User.id == account_id(borrower)).values(account_type=kind)
    )
    await borrower.auth.db.commit()
    if role:
        await set_role(
            borrower, role, dormitory=places.dubki if role == Role.HEADMAN else None
        )
    own_body = settings(places, dormitory_id=str(places.dubki))
    other_body = settings(
        places, city_id=str(places.perm), dormitory_id=str(places.perm_dormitory)
    )
    own = await call(owner, "POST", "/resources", own_body)
    other = await call(owner, "POST", "/resources", other_body)
    assert own.status_code == other.status_code == 201
    own_path, other_path = [
        f"/resources/{response.json()['id']}" for response in (own, other)
    ]

    assert (await call(borrower, "POST", "/resources", own_body)).status_code == (
        201 if can_manage else 403
    )
    assert (await call(borrower, "PUT", own_path, own_body)).status_code == (
        200 if can_manage else 403
    )
    assert (await call(borrower, "PUT", other_path, other_body)).status_code == (
        200 if role == Role.ADMINISTRATOR else 403
    )
    assert (await call(borrower, "PUT", own_path, other_body)).status_code == (
        200 if role == Role.ADMINISTRATOR else 403
    )
    if role == Role.ADMINISTRATOR:
        assert (await call(owner, "PUT", own_path, own_body)).status_code == 200
    assert (await book(borrower, own_path, start)).status_code == (
        201 if can_book else 403
    )
    assert (await book(borrower, other_path, start)).status_code == (
        404 if can_book else 403
    )


async def test_unconfirmed_area_and_archive(
    owner: Account, borrower: Account, places: Places, start: datetime
) -> None:
    await set_role(owner, Role.ADMINISTRATOR)
    body = settings(places, faculty_id=str(places.economics))
    response = await call(owner, "POST", "/resources", body)
    resource = f"/resources/{response.json()['id']}"
    assert (await book(borrower, resource, start)).status_code == 404
    await confirm_areas(owner)
    await confirm_areas(borrower)
    booking = await book(borrower, resource, start)
    assert booking.status_code == 201
    assert (await join(owner, resource, start)).status_code == 201
    assert (await call(owner, "PUT", resource, {**body, "slot_minutes": 15})).json()[
        "code"
    ] == "booking_resource_in_use"
    assert (
        await call(owner, "PUT", resource, {**body, "active": False})
    ).status_code == 200
    assert (await call(borrower, "GET", resource)).status_code == 404
    assert (await call(owner, "GET", "/resources/managed")).json()["items"][0][
        "active"
    ] is False
    assert (await cancel(borrower, booking)).status_code == 200


async def test_fifo_timer_and_accept_racing_direct_booking(  # noqa: PLR0913, PLR0917
    auth: Auth,
    owner: Account,
    borrower: Account,
    places: Places,
    resource: str,
    start: datetime,
) -> None:
    third = await third_account(auth, places)
    assert (await join(borrower, resource, start)).json()[
        "code"
    ] == "booking_queue_free"
    with time_machine.travel(start - timedelta(hours=5), tick=False):
        booking = await book(owner, resource, start)
        assert (await join(owner, resource, start)).json()[
            "code"
        ] == "booking_queue_own_slot"
        duplicates = await asyncio.gather(
            join(borrower, resource, start), join(borrower, resource, start)
        )
        assert sorted(r.status_code for r in duplicates) == [201, 409]
        first = next(r for r in duplicates if r.status_code == 201)
        second = await join(third, resource, start)
        assert first.json()["position"] == 1
        assert second.json()["position"] == 2
        assert (await respond(third, resource, start, second, "accept")).json()[
            "code"
        ] == "booking_offer_missing"
        assert (await cancel(owner, booking)).status_code == 200
        offer = (await row_for(borrower, resource, start))["queue"]
        assert datetime.fromisoformat(offer["expires_at"]) == start - timedelta(hours=3)
    with time_machine.travel(start - timedelta(hours=3), tick=False):
        await drain_deadlines(auth)
        assert (await row_for(borrower, resource, start))["queue"] is None
        assert (
            await respond(borrower, resource, start, first, "accept")
        ).status_code == 409
        offer = (await row_for(third, resource, start))["queue"]
        assert datetime.fromisoformat(offer["expires_at"]) == start - timedelta(hours=1)
        accepted, direct = await asyncio.gather(
            respond(third, resource, start, second, "accept"),
            book(owner, resource, start),
        )
        assert accepted.status_code == 200, accepted.text
        assert direct.json()["code"] == "booking_slot_busy"
        assert accepted.json()["booking"]["slot_count"] == 1
    assert set(await auth.db.scalars(select(QueueEvent.status))) == {
        "waiting",
        "offered",
        "expired",
        "claimed",
    }


async def test_decline_leave_and_open_to_all_inside_cutoff(  # noqa: PLR0913, PLR0917
    auth: Auth,
    owner: Account,
    borrower: Account,
    places: Places,
    resource: str,
    start: datetime,
) -> None:
    third = await third_account(auth, places)
    with time_machine.travel(start - timedelta(hours=2), tick=False) as traveller:
        booking = await book(owner, resource, start)
        first = await join(borrower, resource, start)
        second = await join(third, resource, start)
        assert (await cancel(owner, booking)).status_code == 200
        assert (
            await respond(borrower, resource, start, first, "decline")
        ).status_code == 200
        assert (await row_for(third, resource, start))["queue"][
            "expires_at"
        ] is not None
        assert (
            await respond(third, resource, start, second, "leave")
        ).status_code == 200
        booking = await book(owner, resource, start)
        await join(borrower, resource, start)
        await join(third, resource, start)
        traveller.shift(timedelta(minutes=65))
        assert (await cancel(owner, booking)).status_code == 200
        assert (await row_for(borrower, resource, start))["queue"] is None
        assert (await book(third, resource, start)).status_code == 201
    notices = list(
        await auth.db.scalars(
            select(OutboxMessage).where(
                OutboxMessage.topic == "notifications.send",
                OutboxMessage.payload["type"].astext == "booking.changed",
            )
        )
    )
    assert len(notices) == 1
    assert set(notices[0].payload["recipients"]) == {
        str(account_id(borrower)),
        str(account_id(third)),
    }


async def test_one_reminder_per_group_and_none_after_cancel(
    auth: Auth, owner: Account, borrower: Account, resource: str, start: datetime
) -> None:
    advance = auth.settings.booking_reminder_before
    with time_machine.travel(
        start - advance - timedelta(hours=1), tick=False
    ) as traveller:
        kept = await book(owner, resource, start, 2)
        removed = await book(borrower, resource, start + timedelta(hours=1))
        assert (await cancel(borrower, removed)).status_code == 200
        traveller.move_to(start - advance)
        await asyncio.gather(drain_deadlines(auth), drain_deadlines(auth))
        traveller.shift(timedelta(hours=1))
        await drain_deadlines(auth)
        assert (await cancel(owner, kept)).json()["code"] == "booking_started"
    reminders = list(
        await auth.db.scalars(
            select(OutboxMessage).where(
                OutboxMessage.payload["type"].astext == "booking.reminder",
            )
        )
    )
    assert len(reminders) == 1
    assert reminders[0].payload["params"]["object_id"] == kept.json()["id"]


async def test_assistant_confirmation_uses_real_booking_endpoint(
    auth: Auth,
    borrower: Account,
    resource: str,
    start: datetime,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    await allow_actions(borrower)
    resource_id = resource.rsplit("/", 1)[-1]
    script(
        monkeypatch,
        (
            "book_resource_slot",
            {"resource_id": resource_id, "starts_at": start.isoformat()},
        ),
    )
    exchange = await dialogue(borrower)
    (card,) = exchange["actions"]
    assert card["target_id"] == resource_id
    assert card["parameters"]["slot_count"] == 1
    assert await auth.db.scalar(select(Booking.id)) is None
    response = await resolve(borrower, card)
    assert response.status_code == 200, response.text
    booking = await auth.db.scalar(select(Booking))
    assert booking is not None
    assert booking.via_assistant
