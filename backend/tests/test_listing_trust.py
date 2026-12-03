"""Listing trust thresholds through HTTP on PostgreSQL."""

import asyncio
from datetime import timedelta
from uuid import UUID, uuid4

import httpx2
import pytest
import time_machine

from campus.core import clock
from campus.modules.moderation import DisputeKind
from campus.modules.reputation import rebuild_aggregates
from tests.test_disputes import administrator, moderator, open_case
from tests.test_events_signup import event
from tests.test_listing_purchase import publish_purchase
from tests.test_listing_waitlist import join, my_entry, offer, queuer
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
from tests.test_no_show import long_lived_access, mark, scheduled
from tests.test_profile import Account, Places
from tests.test_profile_aggregates import seed_interaction, seed_review
from tests.test_qr import user_id

__all__ = [
    "administrator",
    "auth",
    "borrower",
    "long_lived_access",
    "moderator",
    "owner",
    "places",
    "staff",
]


def assert_trust_rejection(response: httpx2.Response) -> None:
    assert response.status_code == 409, response.text
    assert response.headers["content-type"].startswith("application/problem+json")
    assert response.json()["code"] == "trust_threshold"


@pytest.mark.parametrize("kind", ["event", "purchase"])
async def test_automatic_admission_uses_completed_count(
    owner: Account, borrower: Account, kind: str
) -> None:
    create = event if kind == "event" else publish_purchase
    listing = await create(owner, trust_min_completed=1)
    path = f"/{listing['id']}/" + ("signup" if kind == "event" else "shares")
    body = {"units": 1} if kind == "purchase" else {}
    details = await request(borrower, "GET", f"/{listing['id']}")
    assert details.json()["trust_min_completed"] == 1
    assert_trust_rejection(await request(borrower, "POST", path, body))

    await seed_interaction(
        owner,
        author_id=user_id(owner),
        participant_id=user_id(borrower),
        city_id=UUID(listing["city_id"]),
        completed_at=clock.now() - timedelta(hours=1),
    )
    await owner.auth.db.commit()
    key = str(uuid4())
    first, replay = await asyncio.gather(
        request(borrower, "POST", path, body, key=key),
        request(borrower, "POST", path, body, key=key),
    )
    assert first.status_code == replay.status_code == (200 if kind == "event" else 201)
    assert first.json() == replay.json()
    items = (await request(owner, "GET", f"/{listing['id']}/interactions")).json()[
        "items"
    ]
    assert len(items) == 1
    assert items[0]["applicant_trust"]["completed_interactions"] == 1


@pytest.mark.parametrize("kind", ["event", "purchase"])
async def test_open_no_show_dispute_stops_blocking_immediately(
    owner: Account, borrower: Account, kind: str
) -> None:
    now = clock.now()
    meeting_at = now + timedelta(hours=2)
    with time_machine.travel(now, tick=False):
        history, interaction = await scheduled(owner, borrower, meeting_at)
    with time_machine.travel(meeting_at + timedelta(days=2), tick=False):
        assert (
            await mark(owner, history, interaction, "Missed the meeting")
        ).status_code == 200
        await rebuild_aggregates(owner.auth.db, owner.auth.settings)
        await owner.auth.db.commit()
        create = event if kind == "event" else publish_purchase
        listing = await create(owner, trust_no_uncontested_no_shows=True)
        path = f"/{listing['id']}/" + ("signup" if kind == "event" else "shares")
        body = {"units": 1} if kind == "purchase" else {}
        assert_trust_rejection(await request(borrower, "POST", path, body))
        opened = await open_case(borrower, DisputeKind.NO_SHOW, history, interaction)
        assert opened.status_code == 201, opened.text
        response = await request(borrower, "POST", path, body)
        assert response.status_code == (200 if kind == "event" else 201), response.text


async def test_manual_acceptance_and_author_only_summary(
    owner: Account,
    borrower: Account,
    staff: Account,
    moderator: Account,
    administrator: Account,
) -> None:
    listing = await publish(owner, trust_min_completed=2, audience="community")
    path = f"/{listing['id']}/interactions"
    response = await reserve(borrower, listing)
    assert response.status_code == 201, response.text
    item = response.json()
    assert item["status"] == "pending"
    assert "applicant_trust" not in item
    incoming = await request(owner, "GET", path)
    assert incoming.json()["items"][0]["applicant_trust"] == {
        "rating": None,
        "completed_interactions": 0,
        "uncontested_no_shows": 0,
        "meets_threshold": False,
    }
    for account in (borrower, staff, moderator, administrator):
        assert (await request(account, "GET", path)).status_code == 403
    assert (await move(owner, listing, item, "accepted")).status_code == 200


async def test_owner_sees_the_published_profile_rating(
    owner: Account, borrower: Account, staff: Account
) -> None:
    listing = await publish(owner, trust_min_completed=3)
    reviewed_at = clock.now() - timedelta(hours=1)
    for reviewer in (owner, owner, staff, staff):
        history, interaction = await seed_interaction(
            owner,
            author_id=user_id(reviewer),
            participant_id=user_id(borrower),
            city_id=UUID(listing["city_id"]),
            completed_at=reviewed_at,
        )
        await seed_review(
            owner,
            history,
            interaction,
            author_id=user_id(reviewer),
            subject_id=user_id(borrower),
            rating=4,
            published_at=reviewed_at,
        )
    await rebuild_aggregates(owner.auth.db, owner.auth.settings)
    await owner.auth.db.commit()
    assert (await reserve(borrower, listing)).status_code == 201
    incoming = await request(owner, "GET", f"/{listing['id']}/interactions")
    trust = incoming.json()["items"][0]["applicant_trust"]
    assert trust["rating"] == pytest.approx(4.0)
    assert trust["completed_interactions"] == 4
    assert trust["meets_threshold"] is True


async def test_threshold_edit_is_author_only_and_preserves_omitted_values(
    owner: Account, borrower: Account, staff: Account
) -> None:
    listing = await publish(owner, trust_min_completed=2)
    path = f"/{listing['id']}"
    edit = {
        "title": listing["title"],
        "description": listing["description"],
        "version": listing["version"],
        "trust_no_uncontested_no_shows": True,
    }
    for account in (borrower, staff):
        assert (await request(account, "PATCH", path, edit)).status_code == 403
    changed = await request(owner, "PATCH", path, edit)
    assert changed.status_code == 200, changed.text
    assert changed.json()["trust_min_completed"] == 2
    assert changed.json()["trust_no_uncontested_no_shows"] is True


async def test_claiming_waitlist_offer_checks_current_threshold(
    owner: Account, borrower: Account, places: Places
) -> None:
    listing = await publish(owner, trust_min_completed=1)
    reserved = (await reserve(borrower, listing)).json()
    queued = await queuer(owner.auth, places, 1)
    assert (await join(queued, listing)).status_code == 201
    assert (await move(owner, listing, reserved, "rejected")).status_code == 200

    assert_trust_rejection(await offer(queued, listing, "accept"))
    assert (await my_entry(queued, listing)).json()["status"] == "offered"
    await seed_interaction(
        owner,
        author_id=user_id(owner),
        participant_id=user_id(queued),
        city_id=UUID(listing["city_id"]),
        completed_at=clock.now() - timedelta(hours=1),
    )
    await owner.auth.db.commit()
    accepted = await offer(queued, listing, "accept")
    assert accepted.status_code == 201, accepted.text
    assert accepted.json()["status"] == "pending"
