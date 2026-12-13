"""The day tool through the assistant's real stream, with an offline model."""

from collections.abc import AsyncIterator
from datetime import UTC, datetime, timedelta
from typing import Any
from uuid import UUID
from zoneinfo import ZoneInfo

import pytest
import time_machine
from pydantic_ai.messages import ModelMessage
from pydantic_ai.models.function import AgentInfo, DeltaToolCalls, FunctionModel
from sqlalchemy import update

from campus.modules.ai import gateway as provider
from campus.modules.ai.day import _day_bounds
from campus.modules.ai.read_tools import CAMPUS_DAY
from campus.modules.identity import Role
from campus.modules.listings import Interaction, InteractionStatus
from tests.test_assistant import URL, _calls, _returns, allow_actions, headers_for, send
from tests.test_events_signup import event, signup
from tests.test_listing_waitlist import queuer
from tests.test_listings import move
from tests.test_listings_skills import accept_option, propose, publish_skill, slot
from tests.test_loan import loan
from tests.test_profile import Account, Places
from tests.test_resource_booking import (
    auth,
    book,
    borrower,
    cancel,
    owner,
    places,
    resource,
    set_role,
    start,
)
from tests.test_rides import ride

__all__ = ["auth", "borrower", "owner", "places", "resource", "start"]


@pytest.mark.parametrize("role", [None, Role.MODERATOR, Role.ADMINISTRATOR])
async def test_my_day_only_shows_current_own_dated_items(  # noqa: PLR0913 - role matrix and authenticated API fixtures
    *,
    owner: Account,
    borrower: Account,
    resource: str,
    start: datetime,
    role: Role | None,
    places: Places,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    if role is not None:
        await set_role(borrower, role)
    await allow_actions(borrower)
    room = await book(borrower, resource, start)
    assert room.status_code == 201, room.text
    other_room = await book(owner, resource, start + timedelta(minutes=30))
    assert other_room.status_code == 201, other_room.text
    removed = await book(borrower, resource, start + timedelta(hours=1))
    assert removed.status_code == 201, removed.text
    cancelled = await cancel(borrower, removed)
    assert cancelled.status_code == 200, cancelled.text

    async def make_event(time: datetime, title: str) -> dict[str, Any]:
        return await event(
            owner,
            title=title,
            starts_at=time.isoformat(),
            ends_at=(time + timedelta(hours=1)).isoformat(),
        )

    attended = await make_event(start + timedelta(hours=2), "Public lecture")
    assert (await signup(borrower, attended)).json()["result"] == "registered"
    cancelled_event = await make_event(start + timedelta(hours=3), "Cancelled signup")
    cancellation = (await signup(borrower, cancelled_event)).json()["interaction"]
    assert (
        await move(borrower, cancelled_event, cancellation, "cancelled")
    ).status_code == 200
    waitlisted = await make_event(start + timedelta(hours=4), "Not confirmed")
    other = await queuer(borrower.auth, places, 99)
    assert (await signup(other, waitlisted)).json()["result"] == "registered"
    assert (await signup(borrower, waitlisted, True)).json()["result"] == "queued"
    await make_event(start + timedelta(hours=5), "Other student's hosted event")

    seen: list[dict[str, Any]] = []

    async def stream(
        messages: list[ModelMessage], info: AgentInfo
    ) -> AsyncIterator[str | DeltaToolCalls]:
        if data := _returns(messages):
            seen.extend(data)
            yield "Your schedule in Campus."
        else:
            tool = next(tool for tool in info.function_tools if tool.name == CAMPUS_DAY)
            assert set(tool.parameters_json_schema["properties"]) == {"day"}
            yield _calls((CAMPUS_DAY, {"day": "tomorrow"}))

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    headers = headers_for(borrower.headers | {"Accept-Language": "en"})
    frames = await send(borrower.auth, "What are my plans tomorrow?", headers)
    assert frames[-1]["event"] == "done", frames
    scheduled = start + timedelta(hours=2)
    zone = ZoneInfo("Europe/Moscow")
    local = start.astimezone(zone)
    assert seen == [
        {
            "campus_api_data": {
                "day": local.date().isoformat(),
                "timezone": zone.key,
                "items": [
                    {
                        "kind": "resource_booking",
                        "title": "Meeting room",
                        "status": "confirmed",
                        "starts_at": local.isoformat(),
                        "ends_at": (local + timedelta(minutes=30)).isoformat(),
                    },
                    {
                        "kind": "event",
                        "title": "Public lecture",
                        "status": "accepted",
                        "starts_at": scheduled.astimezone(zone).isoformat(),
                        "ends_at": (scheduled + timedelta(hours=1))
                        .astimezone(zone)
                        .isoformat(),
                        "listing_id": attended["id"],
                    },
                ],
            }
        }
    ]
    assert [f["listing_id"] for f in frames if f["event"] == "listing"] == [
        attended["id"]
    ]
    exchange = frames[-1]["exchange"]
    assert exchange["actions"] == []
    assert exchange["read_calls"] == ["Read my day in Campus"]
    assert exchange["action_notices"] == [
        {
            "text": "My resource bookings",
            "path": "/my/resource-bookings",
            "options": [],
        }
    ]
    assert (
        (
            (await borrower.auth.client.get(URL, headers=headers)).json()["items"][0][
                "action_notices"
            ]
        )
        == exchange["action_notices"]
    )


async def day_items(account: Account, day: str) -> list[dict[str, Any]]:
    response = await account.auth.client.get(
        "/api/v1/me/assistant/day", headers=account.headers, params={"day": day}
    )
    assert response.status_code == 200, response.text
    return list(response.json()["items"])


async def test_lesson_only_appears_for_teacher_and_student(
    owner: Account, borrower: Account, places: Places, start: datetime
) -> None:
    other = await queuer(borrower.auth, places, 99)
    listing = await publish_skill(owner)
    proposal = await propose(
        borrower, listing, [slot(start), slot(start + timedelta(days=1))]
    )
    assert proposal.status_code == 201, proposal.text
    interaction = proposal.json()
    accepted = await accept_option(
        owner, listing, interaction, interaction["options"][0]["id"]
    )
    assert accepted.status_code == 200, accepted.text

    assert await day_items(other, "tomorrow") == []
    for account in (borrower, owner):
        assert await day_items(account, "tomorrow") == [
            {
                "kind": "scheduled_meeting",
                "title": listing["title"],
                "status": "accepted",
                "starts_at": start.astimezone(ZoneInfo("Europe/Moscow")).isoformat(),
                "listing_id": listing["id"],
            }
        ]


async def test_only_event_spans_midnight_after_late_ride(
    owner: Account, borrower: Account, start: datetime
) -> None:
    departure = start.astimezone(ZoneInfo("Europe/Moscow")).replace(hour=23, minute=50)
    finish = departure + timedelta(minutes=30)
    trip = await ride(owner, departure)
    lecture = await event(
        owner, starts_at=departure.isoformat(), ends_at=finish.isoformat()
    )
    for listing in (trip, lecture):
        assert (await signup(borrower, listing)).json()["result"] == "registered"

    for account in (borrower, owner):
        first = await day_items(account, "tomorrow")
        second = await day_items(account, finish.date().isoformat())
        assert {item["listing_id"] for item in first} == {trip["id"], lecture["id"]}
        assert [item["listing_id"] for item in second] == [lecture["id"]]
        assert second[0]["ends_at"] == finish.isoformat()
        assert second[0] in first
        trip_item = next(item for item in first if item["listing_id"] == trip["id"])
        assert trip_item["starts_at"] == departure.isoformat()
        assert "ends_at" not in trip_item


async def test_completed_loan_with_stale_due_date_is_not_a_commitment(
    borrower: Account, owner: Account, start: datetime
) -> None:
    api = borrower.auth
    _, interaction = await loan(owner, borrower)
    interaction_id = UUID(interaction["id"])
    await api.db.execute(
        update(Interaction)
        .where(Interaction.id == interaction_id)
        .values(stage="issued", return_due_at=start)
    )
    await api.db.commit()

    route = "/api/v1/me/assistant/day"
    query = {"day": "tomorrow"}
    own = await api.client.get(route, headers=borrower.headers, params=query)
    assert own.status_code == 200, own.text
    assert own.headers["Cache-Control"] == "private, no-store"
    assert [item["kind"] for item in own.json()["items"]] == ["return_due"]
    other = await api.client.get(route, headers=owner.headers, params=query)
    assert other.status_code == 200, other.text
    assert other.json()["items"] == []

    # A stale due date must not turn a completed interaction into an obligation.
    await api.db.execute(
        update(Interaction)
        .where(Interaction.id == interaction_id)
        .values(status=InteractionStatus.COMPLETED)
    )
    await api.db.commit()
    own = await api.client.get(route, headers=borrower.headers, params=query)
    assert own.status_code == 200, own.text
    assert own.json()["items"] == []

    invalid = await api.client.get(
        route, headers=borrower.headers, params={"day": "2026-02-30"}
    )
    assert invalid.status_code == 422, invalid.text


def test_day_boundary_uses_profile_zone_and_dst() -> None:
    with time_machine.travel(datetime(2026, 1, 1, 22, tzinfo=UTC), tick=False):
        day, start, end = _day_bounds("today", ZoneInfo("Europe/Moscow"))
        assert day.isoformat() == "2026-01-02"
        assert start == datetime(2026, 1, 1, 21, tzinfo=UTC)
        assert end == datetime(2026, 1, 2, 21, tzinfo=UTC)
    _, start, end = _day_bounds("2026-03-29", ZoneInfo("Europe/Berlin"))
    assert end - start == timedelta(hours=23)


@pytest.mark.parametrize("day", ["2026-02-30", "20260101", "0001-01-01", "9999-12-31"])
def test_invalid_day_is_not_silently_normalized(day: str) -> None:
    with pytest.raises(ValueError, match="Invalid campus day"):
        _day_bounds(day, ZoneInfo("Europe/Moscow"))
