"""Verified meeting discovery and explicit booking through the assistant."""

import asyncio
from datetime import datetime, time, timedelta
from typing import Any
from urllib.parse import urlencode
from uuid import UUID, uuid4
from zoneinfo import ZoneInfo

import pytest
import time_machine
from sqlalchemy import func, select, update

from campus.core import clock
from campus.modules.ai.actions import BOOK_RESOURCE, action_catalog
from campus.modules.booking import Booking
from campus.modules.identity import Role, User
from tests.affiliation_helpers import account_id, confirm_areas
from tests.test_assistant import (
    allow_actions,
    configure,
    dialogue,
    headers_for,
    resolve,
    script,
)
from tests.test_assistant_conversations import create, turn
from tests.test_identity import auth as auth  # noqa: PLC0414
from tests.test_listings import borrower as borrower  # noqa: PLC0414
from tests.test_listings import owner as owner  # noqa: PLC0414
from tests.test_profile import Account, Places
from tests.test_profile import places as places  # noqa: PLC0414
from tests.test_resource_booking import book, call, set_role, settings, third_account


async def create_room(owner: Account, places: Places, **changes: Any) -> str:
    response = await call(owner, "POST", "/resources", settings(places, **changes))
    assert response.status_code == 201, response.text
    room_id: str = response.json()["id"]
    return room_id


async def options(account: Account, **query: Any) -> list[dict[str, Any]]:
    response = await call(
        account,
        "GET",
        f"/resources/meeting-options?{urlencode(query)}",
    )
    assert response.status_code == 200, response.text
    items: list[dict[str, Any]] = response.json()["items"]
    assert len(items) <= 3
    return items


async def search_turn(
    owner: Account,
    borrower: Account,
    places: Places,
    monkeypatch: pytest.MonkeyPatch,
    *,
    conversation_id: str | None = None,
) -> dict[str, Any]:
    await set_role(owner, Role.ADMINISTRATOR)
    await allow_actions(borrower)
    configure(borrower.auth, ai_daily_tokens=500_000, ai_timeout=45.0)
    await create_room(
        owner,
        places,
        name_en="Shared Hall",
        name_ru="Общая аудитория",
        meeting_capacity=5,
    )
    script(
        monkeypatch,
        (
            "find_meeting_options",
            {
                "group_size": 4,
                "day": "tomorrow",
                "after_minute": 540,
                "before_minute": 600,
            },
        ),
    )
    return await turn(
        borrower.auth,
        headers_for(borrower.headers),
        "Find a meeting room for four tomorrow",
        conversation_id,
    )


def choices(exchange: dict[str, Any]) -> list[dict[str, Any]]:
    return [
        option
        for note in exchange["action_notices"]
        for option in note.get("meeting_choices", [])
    ]


def selection_path(exchange: dict[str, Any], choice_id: object) -> str:
    return f"/me/assistant/messages/{exchange['id']}/meeting-options/{choice_id}"


async def test_only_verified_shareable_available_rooms_are_ranked(
    owner: Account, borrower: Account, places: Places
) -> None:
    await set_role(owner, Role.ADMINISTRATOR)
    await confirm_areas(borrower)
    await create_room(owner, places, name_en="Room with no verified capacity")
    await create_room(owner, places, meeting_capacity=2)
    await create_room(owner, places, meeting_capacity=8, dormitory_id=str(places.dubki))
    await create_room(owner, places, meeting_capacity=8, city_id=str(places.perm))
    tight = await create_room(owner, places, meeting_capacity=4)
    roomy = await create_room(owner, places, meeting_capacity=6)
    zone = ZoneInfo("Europe/Moscow")
    tomorrow = clock.now().astimezone(zone).date() + timedelta(days=1)
    blocked = await book(
        owner, f"/resources/{tight}", datetime.combine(tomorrow, time(9), zone)
    )
    assert blocked.status_code == 201

    rows = await options(
        borrower, group_size=4, day="tomorrow", after_minute=540, before_minute=600
    )
    assert [(row["resource_id"], row["meeting_capacity"]) for row in rows] == [
        (roomy, 6),
        (tight, 4),
        (roomy, 6),
    ]
    assert all(
        datetime.fromisoformat(row["starts_at"]).astimezone(zone).date() == tomorrow
        for row in rows
    )
    full_hour = await options(
        borrower,
        group_size=4,
        day=tomorrow,
        after_minute=540,
        before_minute=600,
        duration_minutes=60,
    )
    assert [row["resource_id"] for row in full_hour] == [roomy]
    assert full_hour[0]["slot_count"] == 2
    assert not await options(
        borrower,
        group_size=4,
        day=tomorrow,
        duration_minutes=45,
    )


@pytest.mark.parametrize("stale", [False, True])
async def test_only_confirmed_meeting_yields_shareable_invitation(  # noqa: PLR0915 - full selection and confirmation lifecycle
    owner: Account,
    borrower: Account,
    places: Places,
    monkeypatch: pytest.MonkeyPatch,
    stale: bool,
) -> None:
    exchange = await search_turn(owner, borrower, places, monkeypatch)
    participant = await third_account(owner.auth, places)
    assert len(exchange["read_calls"]) == 1
    assert not exchange["actions"]
    selected, other = choices(exchange)
    room = selected["resource_id"]

    accessible = await call(participant, "GET", f"/resources/{room}/slots")
    assert accessible.status_code == 200
    path = selection_path(exchange, selected["id"])
    assert (await call(participant, "POST", path)).status_code == 404
    assert (
        await call(borrower, "POST", selection_path(exchange, uuid4()))
    ).status_code == 404
    assert (await resolve(borrower, {"id": selected["id"]})).status_code == 404
    # The model cannot smuggle a meeting booking or substitute a different room/time.
    assert (
        "meeting_size"
        not in action_catalog(owner.auth.app.openapi())[BOOK_RESOURCE].schema[
            "properties"
        ]
    )
    script(
        monkeypatch,
        (
            "book_resource_slot",
            {
                "resource_id": room,
                "starts_at": other["starts_at"],
                "slot_count": 1,
                "meeting_size": 4,
            },
        ),
    )
    forged = await dialogue(borrower, "Choose the other time without my selection")
    assert not forged["actions"]
    assert await owner.auth.db.scalar(select(func.count()).select_from(Booking)) == 0

    requests = await asyncio.gather(
        call(
            borrower,
            "POST",
            path,
            {
                "resource_id": str(uuid4()),
                "starts_at": other["starts_at"],
                "meeting_size": 99,
            },
        ),
        call(borrower, "POST", path),
        call(borrower, "POST", selection_path(exchange, other["id"])),
    )
    assert sorted(response.status_code for response in requests) in (
        [200, 200, 409],
        [200, 409, 409],
    )
    successful = [
        response.json() for response in requests if response.status_code == 200
    ]
    assert len({item["id"] for item in successful}) == 1
    card = successful[0]
    if requests[2].status_code == 200:
        selected = other
    assert datetime.fromisoformat(
        card["parameters"]["starts_at"]
    ) == datetime.fromisoformat(selected["starts_at"])
    assert card["parameters"]["meeting_size"] == 4
    assert card["parameters"]["meeting_ends_at"].endswith("+03:00")
    assert "meeting_invitation" not in card
    assert (await resolve(participant, card)).status_code == 404
    assert await owner.auth.db.scalar(select(func.count()).select_from(Booking)) == 0
    if stale:
        reserved = await book(
            owner, f"/resources/{room}", datetime.fromisoformat(selected["starts_at"])
        )
        assert reserved.status_code == 201
        failed = await resolve(borrower, card)
        assert failed.status_code == 409, failed.text
        assert "meeting_invitation" not in failed.json()
        return

    confirmed = await resolve(borrower, card)
    assert confirmed.status_code == 200, confirmed.text
    assert confirmed.json()["state"] == "executed"
    invitation = confirmed.json()["meeting_invitation"]
    assert set(invitation) == {
        "resource_id",
        "resource_name",
        "timezone",
        "starts_at",
        "ends_at",
    }
    assert invitation["resource_id"] == room
    assert invitation["starts_at"] == selected["starts_at"]
    assert invitation["ends_at"] == selected["ends_at"]
    retry = await resolve(borrower, card)
    assert retry.json()["meeting_invitation"] == invitation
    booked = await owner.auth.db.scalar(select(Booking))
    assert booked is not None
    assert booked.resource_id == UUID(room)
    assert booked.user_id == account_id(borrower)
    assert booked.via_assistant


@pytest.mark.parametrize("failure", ["room_changed", "expired"])
async def test_selection_does_not_create_a_stale_card(
    owner: Account,
    borrower: Account,
    places: Places,
    monkeypatch: pytest.MonkeyPatch,
    failure: str,
) -> None:
    exchange = await search_turn(owner, borrower, places, monkeypatch)
    selected, *_ = choices(exchange)
    path = selection_path(exchange, selected["id"])
    if failure == "room_changed":
        room = f"/resources/{selected['resource_id']}"
        result = await call(owner, "PUT", room, settings(places, meeting_capacity=3))
        assert result.status_code == 200
        rejected = await call(borrower, "POST", path)
        assert rejected.json()["code"] == "assistant-action-changed"
    else:
        with time_machine.travel(
            datetime.fromisoformat(selected["expires_at"]), tick=False
        ):
            rejected = await call(borrower, "POST", path)
        assert rejected.json()["code"] == "assistant-action-expired"
    assert rejected.status_code == 409
    assert await owner.auth.db.scalar(select(func.count()).select_from(Booking)) == 0


async def test_named_meeting_choice_and_confirmation_require_originating_dialogue(
    owner: Account,
    borrower: Account,
    places: Places,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    auth = borrower.auth
    headers = borrower.headers
    source = await create(auth, headers_for(headers))
    wrong = await create(auth, headers_for(headers))
    exchange = await search_turn(
        owner, borrower, places, monkeypatch, conversation_id=source
    )
    selected, *_ = choices(exchange)
    selection = f"/api/v1{selection_path(exchange, selected['id'])}"

    for query in ({}, {"conversation_id": wrong}):
        refused = await auth.client.post(
            selection, headers=headers_for(headers), params=query
        )
        assert refused.status_code == 404
    selection_headers = headers_for(headers)
    chosen = await auth.client.post(
        selection, headers=selection_headers, params={"conversation_id": source}
    )
    assert chosen.status_code == 200, chosen.text
    card = chosen.json()
    assert "meeting_invitation" not in card
    confirmation = f"/api/v1/me/assistant/actions/{card['id']}/confirm"
    for query in ({}, {"conversation_id": wrong}):
        refused = await auth.client.post(
            confirmation, headers=headers_for(headers), params=query
        )
        assert refused.status_code == 404
    assert await auth.db.scalar(select(func.count()).select_from(Booking)) == 0
    confirmation_headers = headers_for(headers)
    booked = await auth.client.post(
        confirmation, headers=confirmation_headers, params={"conversation_id": source}
    )
    assert booked.status_code == 200, booked.text
    assert booked.json()["state"] == "executed"
    assert booked.json()["meeting_invitation"]["resource_id"] == selected["resource_id"]

    # Even exact idempotent replays must re-check the current account restriction.
    await auth.db.execute(
        update(User)
        .where(User.id == account_id(borrower))
        .values(deletion_due_at=clock.now() + timedelta(hours=1))
    )
    await auth.db.commit()
    for path, request_headers in (
        (selection, selection_headers),
        (confirmation, confirmation_headers),
    ):
        blocked = await auth.client.post(
            path, headers=request_headers, params={"conversation_id": source}
        )
        assert blocked.status_code == 403, blocked.text
        assert blocked.json()["code"] == "account_deletion_pending"
    assert await auth.db.scalar(select(func.count()).select_from(Booking)) == 1


async def test_retention_expiry_invalidates_unexpired_meeting_card(
    owner: Account,
    borrower: Account,
    places: Places,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    exchange = await search_turn(owner, borrower, places, monkeypatch)
    configure(
        borrower.auth,
        assistant_history_retention=timedelta(minutes=1),
        assistant_action_ttl=timedelta(minutes=5),
    )
    option, *_ = choices(exchange)
    picked = await call(borrower, "POST", selection_path(exchange, option["id"]))
    assert picked.status_code == 200, picked.text
    card = picked.json()
    with time_machine.travel(clock.now() + timedelta(seconds=70), tick=False):
        assert datetime.fromisoformat(card["expires_at"]) > clock.now()
        refused = await resolve(borrower, card)
    assert refused.status_code == 404
    assert await owner.auth.db.scalar(select(func.count()).select_from(Booking)) == 0


async def test_synthetic_invited_member_read_and_decline(
    owner: Account, borrower: Account, places: Places, monkeypatch: pytest.MonkeyPatch
) -> None:
    exchange = await search_turn(owner, borrower, places, monkeypatch)
    recipient = await third_account(owner.auth, places)
    declined_option, *_ = choices(exchange)
    path = selection_path(exchange, declined_option["id"])
    selected = await call(borrower, "POST", path)
    assert selected.status_code == 200, selected.text
    card = selected.json()
    declined = await resolve(borrower, card, "reject")
    assert declined.status_code == 200, declined.text
    assert declined.json()["state"] == "rejected"
    assert "meeting_invitation" not in declined.json()
    assert (await resolve(borrower, card)).status_code == 409
    assert await owner.auth.db.scalar(select(func.count()).select_from(Booking)) == 0

    # A second retained turn supplies a separate offered choice.
    next_exchange = await dialogue(borrower, "Show another meeting room")
    picked, *_ = choices(next_exchange)
    selected = await call(borrower, "POST", selection_path(next_exchange, picked["id"]))
    assert selected.status_code == 200, selected.text
    receipt = await resolve(borrower, selected.json())
    assert receipt.status_code == 200, receipt.text
    invite = receipt.json()["meeting_invitation"]
    room = invite["resource_id"]
    instant = datetime.fromisoformat(invite["starts_at"])
    detail = await call(
        recipient, "GET", f"/resources/{room}?{urlencode({'at': invite['starts_at']})}"
    )
    assert detail.status_code == 200, detail.text
    assert detail.json()["id"] == room
    day = instant.astimezone(ZoneInfo(invite["timezone"])).date()
    grid = await call(recipient, "GET", f"/resources/{room}/slots?day={day}")
    assert grid.status_code == 200, grid.text
    [other_member_slot] = [
        item
        for item in grid.json()["slots"]
        if datetime.fromisoformat(item["starts_at"]) == instant
    ]
    assert not other_member_slot["available"]
    assert (
        await owner.auth.db.scalar(
            select(func.count())
            .select_from(Booking)
            .where(Booking.user_id == account_id(recipient))
        )
        == 0
    )


@pytest.mark.parametrize(
    ("prompt", "question"),
    [
        ("Find a meeting room for four after 18:00", "What date is the meeting?"),
        (
            "Find a room for four after 18:00 on either December 18 or 19, 2026",
            "Which date: December 18 or 19?",
        ),
    ],
    ids=["missing-date", "ambiguous-date"],
)
async def test_meeting_date_clarification_has_no_search_or_booking(
    borrower: Account, monkeypatch: pytest.MonkeyPatch, prompt: str, question: str
) -> None:
    await allow_actions(borrower)
    configure(borrower.auth, ai_daily_tokens=500_000, ai_timeout=45.0)
    script(monkeypatch, ("clarify_action", {"question": question}))

    exchange = await dialogue(borrower, prompt)

    assert exchange["read_calls"] == []
    assert exchange["actions"] == []
    (notice,) = exchange["action_notices"]
    assert notice["text"] == question
    assert not notice.get("options")
    assert not notice.get("meeting_choices")
    assert await borrower.auth.db.scalar(select(func.count()).select_from(Booking)) == 0
