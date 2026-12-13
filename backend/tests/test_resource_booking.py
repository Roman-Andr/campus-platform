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
    assert (await call(borrower, "POST", "/resources", other_body)).status_code == (
        201 if role == Role.ADMINISTRATOR else 403
    )
    managed = await call(borrower, "GET", "/resources/managed")
    assert managed.status_code == (200 if can_manage else 403)
    if can_manage:
        ids = {row["id"] for row in managed.json()["items"]}
        assert own.json()["id"] in ids
        assert (other.json()["id"] in ids) == (role == Role.ADMINISTRATOR)
        scopes = managed.json()["areas"]
        assert [area["dormitory_id"] for area in scopes] == (
            [str(places.dubki)] if role == Role.HEADMAN else []
        )
        filtered = await call(
            borrower, "GET", f"/resources/managed?dormitory_id={places.perm_dormitory}"
        )
        assert bool(filtered.json()["items"]) == (role == Role.ADMINISTRATOR)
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
    for path, body, allowed in [
        (own_path, own_body, can_manage),
        (other_path, other_body, role == Role.ADMINISTRATOR),
    ]:
        archive = await call(borrower, "PUT", path, {**body, "active": False})
        assert archive.status_code == (200 if allowed else 403)
        if allowed:
            assert archive.json()["active"] is False


async def test_unconfirmed_area_and_archive(
    owner: Account, borrower: Account, places: Places, start: datetime
) -> None:
    await set_role(owner, Role.ADMINISTRATOR)
    body = settings(places, faculty_id=str(places.economics))
    response = await call(owner, "POST", "/resources", body)
    resource = f"/resources/{response.json()['id']}"
    for path in (resource, resource + "/slots"):
        assert (await call(borrower, "GET", path)).status_code == 404
    assert (await book(borrower, resource, start)).status_code == 404
    assert (await join(borrower, resource, start)).status_code == 404
    denied_reply = await call(
        borrower,
        "POST",
        f"{resource}/slot-queue/reply",
        {"starts_at": start.isoformat(), "entry_id": str(uuid4()), "decision": "leave"},
    )
    assert denied_reply.status_code == 404
    await confirm_areas(owner)
    await confirm_areas(borrower)
    booking = await book(borrower, resource, start)
    assert booking.status_code == 201
    assert (await join(owner, resource, start)).status_code == 201
    conflict = await call(owner, "PUT", resource, {**body, "slot_minutes": 15})
    assert conflict.status_code == 409
    assert conflict.json()["code"] == "booking_resource_in_use"
    assert datetime.fromisoformat(conflict.json()["available_at"]) == start + timedelta(
        minutes=30
    )
    assert (
        await call(owner, "PUT", resource, {**body, "active": False})
    ).status_code == 200
    assert (await call(borrower, "GET", resource)).status_code == 404
    assert (await call(owner, "GET", "/resources/managed")).json()["items"][0][
        "active"
    ] is False
    assert (await cancel(borrower, booking)).status_code == 200


@pytest.mark.parametrize(
    ("changes", "pointer"),
    [
        ({"slot_minutes": 0}, "#/slot_minutes"),
        ({"daily_limit": 0}, "#/daily_limit"),
        ({"consecutive_limit": 4}, "#/consecutive_limit"),
        ({"hours": [{"weekday": 0, "opens": 0, "closes": 20}]}, "#/hours/0/closes"),
        (
            {
                "hours": [
                    {"weekday": 0, "opens": 480, "closes": 600},
                    {"weekday": 0, "opens": 540, "closes": 660},
                ]
            },
            "#/hours/1/opens",
        ),
    ],
)
async def test_resource_field_validation(
    owner: Account, places: Places, changes: dict[str, Any], pointer: str
) -> None:
    await set_role(owner, Role.ADMINISTRATOR)
    response = await call(owner, "POST", "/resources", settings(places, **changes))
    assert response.status_code == 422
    assert response.json()["errors"][0]["pointer"] == pointer


async def test_managed_filters_and_versioned_writes(
    owner: Account, places: Places
) -> None:
    await set_role(owner, Role.ADMINISTRATOR)
    draft = settings(places, description="Equipment available at reception")
    university = await call(owner, "POST", "/resources", draft)
    faculty = await call(
        owner, "POST", "/resources", settings(places, faculty_id=str(places.economics))
    )
    assert university.status_code == faculty.status_code == 201
    resource = university.json()
    assert resource["description"] == draft["description"]
    url = f"/resources/{resource['id']}?version={resource['version']}"
    key = str(uuid4())
    # Older callers omit description when replacing a resource.
    body = settings(places, active=False)
    archived = await call(owner, "PUT", url, body, key=key)
    replay = await call(owner, "PUT", url, body, key=key)
    assert archived.status_code == replay.status_code == 200
    assert archived.json() == replay.json()
    assert archived.json()["description"] == resource["description"]
    stale = await call(owner, "PUT", url, draft)
    assert stale.status_code == 409
    assert stale.json()["current_version"] == archived.json()["version"]
    for query, expected in [
        ("?active=false&area_kind=university", [resource["id"]]),
        (f"?active=true&faculty_id={places.economics}", [faculty.json()["id"]]),
        ("?active=true&area_kind=university", []),
        (f"?city_id={places.perm}", []),
    ]:
        result = await call(owner, "GET", "/resources/managed" + query)
        assert result.status_code == 200
        assert [row["id"] for row in result.json()["items"]] == expected


async def test_deferred_resource_change_waits_for_new_commitments(
    owner: Account, borrower: Account, places: Places, resource: str, start: datetime
) -> None:
    await confirm_areas(borrower)
    assert (await book(borrower, resource, start)).status_code == 201
    replacement = settings(places, slot_minutes=15, description="New description")
    url = resource + "?version=1&defer=true"
    staged = await call(owner, "PUT", url, replacement)
    assert staged.status_code == 200
    details = staged.json()
    assert details["slot_minutes"] == 30
    assert details["description"] == "New description"
    pending = details["pending_change"]
    assert pending["settings"]["slot_minutes"] == 15
    assert datetime.fromisoformat(pending["effective_at"]) == start + timedelta(
        minutes=30
    )
    assert "actor_id" not in pending
    later = start + timedelta(hours=2)
    assert (await book(borrower, resource, later)).status_code == 201

    with time_machine.travel(start + timedelta(minutes=30), tick=False):
        await drain_deadlines(owner.auth)
        details = (await call(owner, "GET", "/resources/managed")).json()["items"][0]
        assert details["slot_minutes"] == 30
        assert datetime.fromisoformat(details["pending_change"]["effective_at"]) == (
            later + timedelta(minutes=30)
        )

    with time_machine.travel(later + timedelta(minutes=30), tick=False):
        await drain_deadlines(owner.auth)
        details = (await call(owner, "GET", "/resources/managed")).json()["items"][0]
        assert details["slot_minutes"] == 15
        assert details["pending_change"] is None
        assert details["version"] == 3


async def test_archiving_discards_a_deferred_resource_change(
    owner: Account, borrower: Account, places: Places, resource: str, start: datetime
) -> None:
    assert (await book(borrower, resource, start)).status_code == 201
    staged = await call(
        owner, "PUT", resource + "?defer=true", settings(places, slot_minutes=15)
    )
    assert staged.json()["pending_change"] is not None
    archived = await call(owner, "PUT", resource, settings(places, active=False))
    assert archived.json()["pending_change"] is None
    with time_machine.travel(start + timedelta(minutes=30), tick=False):
        await drain_deadlines(owner.auth)
        details = (await call(owner, "GET", "/resources/managed")).json()["items"][0]
        assert details["slot_minutes"] == 30
        assert details["active"] is False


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


async def test_assistant_cancels_own_resource_booking_only_after_confirmation(
    owner: Account,
    borrower: Account,
    resource: str,
    start: datetime,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    await allow_actions(borrower)
    booking = await book(borrower, resource, start, 2)
    assert booking.status_code == 201, booking.text
    booking_id = booking.json()["id"]
    waiting = await join(owner, resource, start)
    assert waiting.status_code == 201, waiting.text
    script(monkeypatch, ("cancel_resource_booking", {"booking_id": booking_id}))
    (card,) = (await dialogue(borrower, "Cancel my room booking tomorrow"))["actions"]
    assert card["operation"] == "cancel_resource_booking"
    assert card["target_id"] == booking_id
    assert card["target_label"] == "Переговорная"
    assert card["label"] == "Отменить бронь ресурса"  # noqa: RUF001
    assert (
        card["parameters"]["starts_at"]
        == start.astimezone(ZoneInfo("Europe/Moscow")).isoformat()
    )
    assert card["parameters"]["slot_count"] == 2
    assert card["parameters"]["timezone"] == "Europe/Moscow"
    assert card["state"] == "proposed"

    assert (await resolve(owner, card)).status_code == 404
    assert (await dialogue(borrower, "Да, подтверждаю."))["actions"] == []
    slots = select(func.count()).select_from(BookedSlot).where(BookedSlot.active)
    assert await borrower.auth.db.scalar(slots) == 2
    assert (
        await borrower.auth.db.scalar(
            select(Booking.cancelled_at).where(Booking.id == UUID(booking_id))
        )
        is None
    )
    assert (
        await borrower.auth.db.scalar(
            select(func.count())
            .select_from(QueueEvent)
            .where(QueueEvent.status == "offered")
        )
        == 0
    )

    first, repeated = await asyncio.gather(
        resolve(borrower, card), resolve(borrower, card)
    )
    assert first.status_code == repeated.status_code == 200
    assert first.json() == repeated.json()
    assert first.json()["state"] == "executed"
    assert first.json()["label"] == "Cancel this resource booking"
    assert await borrower.auth.db.scalar(slots) == 0
    assert (
        await borrower.auth.db.scalar(
            select(Booking.cancelled_at).where(Booking.id == UUID(booking_id))
        )
        is not None
    )
    assert (
        await borrower.auth.db.scalar(
            select(func.count())
            .select_from(QueueEvent)
            .where(QueueEvent.status == "offered")
        )
        == 1
    )


async def test_assistant_booking_cancellation_proposal_is_owner_scoped(
    owner: Account,
    borrower: Account,
    resource: str,
    start: datetime,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    booking = await book(borrower, resource, start)
    assert booking.status_code == 201
    await allow_actions(owner)  # Administrator rights do not widen the tool.
    script(
        monkeypatch,
        ("cancel_resource_booking", {"booking_id": booking.json()["id"]}),
    )
    exchange = await dialogue(owner, "Cancel this room booking")
    assert exchange["actions"] == []
    (notice,) = exchange["action_notices"]
    assert notice["path"] == "/"
    assert notice["text"] == "Запрошенный ресурс не существует."  # noqa: RUF001
    assert (await row_for(owner, resource, start))["available"] is False


@pytest.mark.parametrize("change", ["manual-cancel", "expiry"])
async def test_assistant_refuses_stale_resource_cancellation(
    borrower: Account,
    resource: str,
    start: datetime,
    monkeypatch: pytest.MonkeyPatch,
    change: str,
) -> None:
    await allow_actions(borrower)
    booking = await book(borrower, resource, start)
    assert booking.status_code == 201
    script(
        monkeypatch,
        ("cancel_resource_booking", {"booking_id": booking.json()["id"]}),
    )
    now = clock.now()
    with time_machine.travel(now, tick=False) as traveller:
        (card,) = (await dialogue(borrower))["actions"]
        if change == "manual-cancel":
            assert (await cancel(borrower, booking)).status_code == 200
            assert (await cancel(borrower, booking)).status_code == 200
            code = "booking_already_cancelled"
        else:
            traveller.shift(borrower.auth.settings.assistant_action_ttl)
            code = "assistant-action-expired"
        failure = await resolve(borrower, card)
        assert failure.status_code == 409, failure.text
        assert failure.json()["code"] == code
        repeated = await resolve(borrower, card)
        assert repeated.json() == failure.json()
    assert (await row_for(borrower, resource, start))["available"] is (
        change == "manual-cancel"
    )


async def test_verified_meeting_capacity_is_optional_and_manager_owned(
    owner: Account,
    borrower: Account,
    places: Places,
    resource: str,
    start: datetime,
) -> None:
    original = await call(borrower, "GET", resource)
    assert original.status_code == 200
    assert "meeting_capacity" not in original.json()

    denied = await call(borrower, "PUT", resource, settings(places, meeting_capacity=8))
    assert denied.status_code == 403
    for invalid in (-1, 2**31, True, "8"):
        rejected = await call(
            owner, "PUT", resource, settings(places, meeting_capacity=invalid)
        )
        assert rejected.status_code == 422, rejected.text

    managed = await call(owner, "PUT", resource, settings(places, meeting_capacity=8))
    assert managed.status_code == 200
    assert managed.json()["meeting_capacity"] == 8
    snapshot = await call(borrower, "GET", resource)
    assert snapshot.json()["meeting_capacity"] == 8

    stale_client = await call(owner, "PUT", resource, settings(places))
    assert stale_client.status_code == 200
    assert stale_client.json()["meeting_capacity"] == 8
    assert stale_client.json()["version"] == managed.json()["version"]

    # Removing eligibility is not a schedule change and does not erase bookings
    # or prevent ordinary use of the resource.
    assert (await book(borrower, resource, start)).status_code == 201
    cleared = await call(
        owner, "PUT", resource, settings(places, meeting_capacity=None)
    )
    assert cleared.status_code == 200
    assert cleared.json()["meeting_capacity"] is None
    assert (await row_for(borrower, resource, start))["booked_by_me"]
    assert (
        await book(borrower, resource, start + timedelta(minutes=30))
    ).status_code == 201

    configured = await call(
        owner, "PUT", resource, settings(places, meeting_capacity=4)
    )
    assert configured.json()["meeting_capacity"] == 4
    zero_clear = await call(
        owner, "PUT", resource, settings(places, meeting_capacity=0)
    )
    assert zero_clear.json()["meeting_capacity"] is None
