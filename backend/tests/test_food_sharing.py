"""Food sharing through the listing API and scheduler on PostgreSQL."""

import asyncio
from datetime import timedelta
from typing import Any
from uuid import uuid4

import pytest
import time_machine

from campus.core import clock
from tests.test_assistant import allow_actions, dialogue, resolve, script
from tests.test_identity import Auth
from tests.test_listing_reservation_exchange import (
    accept_meeting,
    deadlines,
    interaction_events,
    long_lived_test_access,
    notifications,
    own_interaction,
    participant,
    propose,
    settings,
)
from tests.test_listings import (
    auth,
    borrower,
    move,
    owner,
    places,
    publish,
    request,
    reserve,
    staff,
)
from tests.test_profile import Account, Places

__all__ = ["auth", "borrower", "long_lived_test_access", "owner", "places", "staff"]


@pytest.fixture
async def food_category(owner: Account) -> dict[str, Any]:
    rows: list[dict[str, Any]] = (await request(owner, "GET", "/categories")).json()[
        "items"
    ]
    return next(row for row in rows if row["code"] == "food")


def food_body(category: dict[str, Any], **values: Any) -> dict[str, Any]:
    return {
        "category_id": category["id"],
        "title": "Apples",
        "description": "Pick up at the library",
        **values,
    }


async def test_food_publication_boundaries_idempotency_and_filter(
    owner: Account, borrower: Account, food_category: dict[str, Any]
) -> None:
    assert food_category["food_lifetime_minutes"] == 24 * 60
    for locale, expected in (("ru", "Еда"), ("en", "Food")):
        response = await owner.auth.client.get(
            "/api/v1/listings/categories",
            headers={**owner.headers, "Accept-Language": locale},
        )
        rows = response.json()["items"]
        assert next(row for row in rows if row["id"] == food_category["id"])[
            "name"
        ] == (expected)
    settings(owner, food_lifetime_minutes=90)
    now = clock.now()
    limit = now + timedelta(minutes=90)
    with time_machine.travel(now, tick=False):
        key = str(uuid4())
        body = food_body(food_category)
        created = await request(owner, "POST", "/giveaways", body, key=key)
        assert created.status_code == 201, created.text
        listing = created.json()
        assert listing["is_food"]
        assert listing["expires_at"] == limit.isoformat().replace("+00:00", "Z")
        replay = await request(owner, "POST", "/giveaways", body, key=key)
        assert replay.json() == listing
        for invalid in (now - timedelta(seconds=1), now, limit + timedelta(seconds=1)):
            response = await request(
                owner,
                "POST",
                "/giveaways",
                {**body, "food_expires_at": invalid.isoformat()},
            )
            assert response.status_code == 422
            assert response.headers["content-type"] == "application/problem+json"
            assert response.json()["code"] == "food_expiry_invalid"
        earlier = now + timedelta(minutes=20)
        accepted = [
            await publish(owner, **body, food_expires_at=due.isoformat())
            for due in (earlier, limit)
        ]
        assert accepted[0]["expires_at"] == earlier.isoformat().replace("+00:00", "Z")
        await publish(owner)
        result = await request(borrower, "GET", f"?category_id={food_category['id']}")
        assert {row["id"] for row in result.json()["items"]} == {
            listing["id"],
            *(item["id"] for item in accepted),
        }


async def test_food_category_only_for_giveaways_and_fixed_after_publication(
    owner: Account, food_category: dict[str, Any]
) -> None:
    starts_at = clock.now() + timedelta(days=1)
    event = {"starts_at": starts_at.isoformat(), "location": "Library", "capacity": 2}
    for path, details in (
        ("/exchanges", {}),
        ("/loans", {"loan_days": 1}),
        ("/skills", {"direction": "teach"}),
        ("/help-requests", {"actual_until": starts_at.isoformat()}),
        ("/events", {**event, "ends_at": (starts_at + timedelta(hours=1)).isoformat()}),
        ("/rides", {**event, "destination": "Main campus"}),
        (
            "/purchases",
            {
                "price_per_unit": "1.00",
                "min_units": 1,
                "max_units": 2,
                "collection_deadline": starts_at.isoformat(),
            },
        ),
    ):
        response = await request(
            owner, "POST", path, food_body(food_category, **details)
        )
        assert response.status_code == 422, (path, response.text)
        assert response.json()["code"] == "listing_category_invalid", (
            path,
            response.text,
        )

    plain = await publish(owner)
    food = await publish(owner, **food_body(food_category))
    for listing, category_id in (
        (plain, food_category["id"]),
        (food, plain["category_id"]),
    ):
        response = await request(
            owner,
            "PATCH",
            f"/{listing['id']}",
            {
                "version": listing["version"],
                "category_id": category_id,
                "title": listing["title"],
                "description": listing["description"],
            },
        )
        assert response.status_code == 422, response.text
        assert response.json()["code"] == "listing_category_invalid"


async def assert_food_reservation_expired(
    owner: Account,
    borrower: Account,
    listing: dict[str, Any],
    interaction: dict[str, Any],
    booking: str | None,
) -> None:
    cancelled = await own_interaction(borrower, interaction)
    assert cancelled["status"] == "cancelled"
    assert cancelled["cancelled_by"] == "system"
    assert cancelled["late_cancelled"] is False
    assert cancelled["reservation_due_at"] is None
    assert cancelled["response_due_at"] is None
    history = await interaction_events(borrower, listing, interaction)
    event = history[-1]
    assert event["previous_status"] == (
        "pending" if booking == "pending" else "accepted"
    )
    assert event["status"] == "cancelled"
    assert event["reason"] == "listing_expired"
    assert (await move(owner, listing, interaction, "accepted")).status_code == 409
    messages = [
        msg.payload
        for msg in await notifications(owner)
        if msg.payload.get("type") == "listing.cancelled"
    ]
    assert len(messages) == 1
    assert set(messages[0]["recipients"]) == {
        listing["author_id"],
        interaction["participant_id"],
    }


@pytest.mark.parametrize("booking", [None, "pending", "accepted", "meeting"])
async def test_food_deadline_expires_listing_and_cancels_reservation_once(
    owner: Account,
    borrower: Account,
    food_category: dict[str, Any],
    booking: str | None,
) -> None:
    now = clock.now()
    due = now + timedelta(minutes=30)
    interaction = None
    with time_machine.travel(now, tick=False):
        listing = await publish(
            owner, **food_body(food_category), food_expires_at=due.isoformat()
        )
        if booking is not None:
            response = await reserve(borrower, listing)
            assert response.status_code == 201, response.text
            interaction = response.json()
            assert interaction["response_due_at"] == listing["expires_at"]
            if booking != "pending":
                response = await move(owner, listing, interaction, "accepted")
                assert response.status_code == 200, response.text
                assert response.json()["reservation_due_at"] == listing["expires_at"]
            if booking == "meeting":
                too_late = await propose(
                    owner, listing, interaction, due + timedelta(seconds=1)
                )
                assert too_late.status_code == 422
                assert too_late.json()["code"] == "food_meeting_too_late"
                proposal = await propose(owner, listing, interaction, due)
                assert proposal.status_code == 200, proposal.text
                accepted = await accept_meeting(
                    borrower, listing, interaction, proposal.json()["version"]
                )
                assert accepted.status_code == 200, accepted.text
                state = await own_interaction(borrower, interaction)
                assert state["reservation_due_at"] == listing["expires_at"]

    path = f"/{listing['id']}"
    with time_machine.travel(due - timedelta(microseconds=1), tick=False):
        await deadlines(owner)
        detail = await request(owner, "GET", path)
        assert detail.json()["status"] == ("active" if booking is None else "busy")
        assert not any(
            msg.payload.get("type") == "listing.cancelled"
            for msg in await notifications(owner)
        )

    with time_machine.travel(due, tick=False):
        late = await reserve(borrower, listing)
        assert late.status_code == 409
        if booking == "pending" and interaction is not None:
            assert (
                await move(owner, listing, interaction, "accepted")
            ).status_code == 409
        await asyncio.gather(deadlines(owner), deadlines(owner))
        assert await deadlines(owner) == 0
        assert (await request(owner, "GET", path)).json()["status"] == "expired"
        assert (
            await request(borrower, "GET", f"?category_id={food_category['id']}")
        ).json()["items"] == []
        if interaction is not None:
            await assert_food_reservation_expired(
                owner, borrower, listing, interaction, booking
            )


@pytest.fixture
async def outsider(auth: Auth, places: Places) -> Account:
    return await participant(auth, places, 2)


async def test_food_author_permissions_draft_and_republish(
    owner: Account,
    borrower: Account,
    staff: Account,
    food_category: dict[str, Any],
    outsider: Account,
) -> None:
    now = clock.now()
    due = now + timedelta(minutes=15)
    with time_machine.travel(now, tick=False):
        listing = await publish(owner, **food_body(food_category), draft=True)
        path = f"/{listing['id']}"
        body = {"food_expires_at": due.isoformat()}
        assert listing["expires_at"] is None
        assert (
            await request(borrower, "POST", path + "/publish", body)
        ).status_code == 403
        published = await request(owner, "POST", path + "/publish", body)
        assert published.status_code == 200, published.text
        assert published.json()["expires_at"] == due.isoformat().replace("+00:00", "Z")
        assert (await request(borrower, "POST", path + "/extend")).status_code == 403
        assert (await request(owner, "POST", path + "/extend")).status_code == 409
        assert (
            await request(owner, "POST", path + "/publish", body)
        ).status_code == 409
        assert (await reserve(owner, listing)).status_code == 403
        assert (await reserve(staff, listing)).status_code == 403
        pending = await reserve(borrower, listing)
        assert pending.status_code == 201, pending.text
        interaction = pending.json()
        for actor in (borrower, outsider):
            assert (
                await move(actor, listing, interaction, "accepted")
            ).status_code == 403
        assert (await move(owner, listing, interaction, "accepted")).status_code == 200
        assert (await propose(outsider, listing, interaction, due)).status_code == 403
        proposal = await propose(borrower, listing, interaction, due)
        assert proposal.status_code == 200, proposal.text
        assert (
            await accept_meeting(outsider, listing, interaction, 1)
        ).status_code == 403

    with time_machine.travel(due, tick=False):
        await deadlines(owner)
        assert (
            await request(owner, "POST", path + "/publish", body)
        ).status_code == 422
        fresh = await request(owner, "POST", path + "/publish")
        assert fresh.status_code == 200, fresh.text
        assert fresh.json()["status"] == "active"
        assert fresh.json()["expires_at"] == (
            due + timedelta(days=1)
        ).isoformat().replace("+00:00", "Z")


async def test_food_waitlist_offer_and_claim_share_the_deadline(
    owner: Account, borrower: Account, outsider: Account, food_category: dict[str, Any]
) -> None:
    now = clock.now()
    due = now + timedelta(minutes=30)
    with time_machine.travel(now, tick=False):
        listing = await publish(
            owner, **food_body(food_category), food_expires_at=due.isoformat()
        )
        path = f"/{listing['id']}"
        pending = await reserve(borrower, listing)
        assert pending.status_code == 201, pending.text
        assert (await request(outsider, "POST", path + "/waitlist")).status_code == 201
        refused = await move(owner, listing, pending.json(), "rejected")
        assert refused.status_code == 200, refused.text
        offer = (await request(outsider, "GET", path + "/waitlist/me")).json()
        assert offer["offer_expires_at"] == listing["expires_at"]
        reply = await request(
            outsider,
            "POST",
            path + "/waitlist/offer/accept",
            {"entry_id": offer["id"], "offer_revision": offer["offer_revision"]},
        )
        assert reply.status_code == 201, reply.text
        reservations = (await request(outsider, "GET", "/reservations/mine")).json()
        assert reservations["items"][0]["response_due_at"] == listing["expires_at"]


async def test_assistant_card_shows_food_deadline_and_confirms_normally(
    owner: Account,
    borrower: Account,
    food_category: dict[str, Any],
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    await allow_actions(borrower)
    now = clock.now()
    with time_machine.travel(now, tick=False):
        listing = await publish(
            owner,
            **food_body(food_category),
            food_expires_at=(now + timedelta(seconds=30)).isoformat(),
        )
        script(monkeypatch, ("reserve_giveaway", {"listing_id": listing["id"]}))
        card = (await dialogue(borrower))["actions"][0]
        assert card["parameters"]["food_expires_at"] == listing["expires_at"]
        assert card["expires_at"] == listing["expires_at"]
        assert (await resolve(borrower, card)).json()["state"] == "executed"
