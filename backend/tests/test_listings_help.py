"""Help requests: applications, executor selection, reserve and deadlines."""

import asyncio
from datetime import UTC, datetime, timedelta
from typing import Any
from uuid import UUID, uuid4

import httpx2
import pytest
import time_machine
from pydantic import SecretStr
from sqlalchemy import func, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncEngine

from campus.core import clock
from campus.core.db import create_session_factory
from campus.core.deadlines import Deadline, process_due_deadlines
from campus.modules.files import File
from campus.modules.identity import User
from campus.modules.listings import (
    Interaction,
    InteractionStatus,
    Listing,
    ListingEvent,
    ListingStatus,
    locked,
    transition,
)
from campus.modules.listings import api as listing_api
from tests.test_identity import Auth
from tests.test_listings import (
    auth,
    borrower,
    move,
    owner,
    places,
    request,
    staff,
)
from tests.test_profile import Account, Places, moscow_profile

__all__ = ["auth", "borrower", "owner", "places", "staff"]

ROOT = "/api/v1/listings"


@pytest.fixture(autouse=True)
def long_lived_test_access(auth: Auth) -> None:
    """Keep HTTP credentials valid while moving time by days."""
    auth.settings = auth.settings.model_copy(
        update={"access_token_ttl": timedelta(days=365)}
    )
    auth.app.state.settings = auth.settings


def instant(at: datetime) -> str:
    return at.astimezone(UTC).isoformat().replace("+00:00", "Z")


def parse_instant(value: str) -> datetime:
    return datetime.fromisoformat(value.replace("Z", "+00:00"))


async def category(account: Account) -> str:
    response = await request(account, "GET", "/categories")
    assert response.status_code == 200, response.text
    result: str = response.json()["items"][0]["id"]
    return result


async def publish_help(
    account: Account, *, actual_until: datetime | None = None, **overrides: Any
) -> httpx2.Response:
    data: dict[str, Any] = {
        "category_id": await category(account),
        "title": "Help to move a couch",
        "description": "Two floors, no elevator, around 30 minutes.",
        "actual_until": instant(actual_until or clock.now() + timedelta(days=7)),
        **overrides,
    }
    return await request(account, "POST", "/help-requests", data)


async def help_request(account: Account, **overrides: Any) -> dict[str, Any]:
    response = await publish_help(account, **overrides)
    assert response.status_code == 201, response.text
    result: dict[str, Any] = response.json()
    return result


async def respond(
    account: Account, listing: dict[str, Any], key: str | None = None
) -> httpx2.Response:
    return await request(account, "POST", f"/{listing['id']}/responses", key=key)


async def respond_ok(account: Account, listing: dict[str, Any]) -> dict[str, Any]:
    response = await respond(account, listing)
    assert response.status_code == 201, response.text
    result: dict[str, Any] = response.json()
    return result


async def participant(auth: Auth, places: Places, number: int) -> Account:
    account = Account(
        auth, await auth.login(email=f"responder{number}@university.example")
    )
    assert (await account.put(moscow_profile(places))).status_code == 200
    return account


async def run_deadlines(account: Account) -> int:
    assert isinstance(account.auth.db.bind, AsyncEngine)
    return await process_due_deadlines(
        create_session_factory(account.auth.db.bind), account.auth.settings
    )


async def reload(account: Account) -> None:
    await account.auth.db.rollback()
    account.auth.db.expire_all()


async def interactions(
    account: Account, listing: dict[str, Any], status: InteractionStatus
) -> list[Interaction]:
    await reload(account)
    return list(
        await account.auth.db.scalars(
            select(Interaction).where(
                Interaction.listing_id == UUID(listing["id"]),
                Interaction.status == status,
            )
        )
    )


async def test_help_request_has_author_relevance_deadline(
    owner: Account, borrower: Account
) -> None:
    now = clock.now()
    until = now + timedelta(days=5)
    with time_machine.travel(now, tick=False):
        listing = await help_request(owner, actual_until=until)
        assert listing["kind"] == "help"
        assert parse_instant(listing["expires_at"]) == until
        assert listing["status"] == "active"
        feed = (await request(borrower, "GET", "?kind=help")).json()["items"]
        assert listing["id"] in [item["id"] for item in feed]


async def test_help_deadline_must_fit_the_listing_lifetime(owner: Account) -> None:
    now = clock.now()
    lifetime = owner.auth.settings.listing_lifetime
    with time_machine.travel(now, tick=False):
        late = await publish_help(
            owner, actual_until=now + lifetime + timedelta(seconds=1)
        )
        assert late.status_code == 422
        assert late.json()["code"] == "help_deadline_invalid"
        assert late.headers["content-type"] == "application/problem+json"

        past = await publish_help(owner, actual_until=now - timedelta(seconds=1))
        assert past.status_code == 422
        assert past.json()["code"] == "help_deadline_invalid"

        # The listing lifetime itself is allowed.
        edge = await publish_help(owner, actual_until=now + lifetime)
        assert edge.status_code == 201, edge.text


async def private_help_draft(
    owner: Account, places: Places, *, with_photo: bool = True
) -> Listing:
    draft = Listing(
        author_id=UUID(owner.tokens["user"]["id"]),
        kind="help",
        title="Private draft text",
        description="Only the author should see this before publishing.",
        status=ListingStatus.DRAFT,
        visibility="city",
        city_id=places.moscow,
        category_id=UUID(await category(owner)),
    )
    owner.auth.db.add(draft)
    await owner.auth.db.flush()
    if with_photo:
        owner.auth.app.state.settings = owner.auth.settings.model_copy(
            update={
                "s3_endpoint_url": "http://storage.test",
                "s3_access_key": SecretStr("test-key"),
                "s3_secret_key": SecretStr("test-secret"),
            }
        )
        now = clock.now()
        owner.auth.db.add(
            File(
                owner_id=draft.author_id,
                key=f"listing-photo/{uuid4()}",
                status="ready",
                listing_id=draft.id,
                position=0,
                upload_expires_at=now,
                expires_at=now + timedelta(days=1),
            )
        )
    await owner.auth.db.commit()
    return draft


def draft_publication(draft: Listing, until: datetime) -> dict[str, Any]:
    return {
        "version": draft.version,
        "category_id": str(draft.category_id),
        "title": "Edited help request",
        "description": "Help moving a desk after class.",
        "actual_until": instant(until),
        "help_location": "  Library  ",
    }


async def test_private_help_draft_requires_dedicated_versioned_publication(
    owner: Account, borrower: Account, places: Places
) -> None:
    draft = await private_help_draft(owner, places)
    draft_id, original = draft.id, draft.version
    path = f"/{draft_id}"
    until = clock.now() + timedelta(days=2)
    payload = draft_publication(draft, until)
    assert (await request(borrower, "GET", path)).status_code == 404
    assert (
        await request(borrower, "POST", f"{path}/publish-help-draft", payload)
    ).status_code == 404
    assert (await request(owner, "POST", f"{path}/publish")).status_code == 409
    assert (await request(owner, "POST", f"{path}/cancel")).status_code == 409
    edit = {k: payload[k] for k in ("version", "title", "description")}
    assert (await request(owner, "PATCH", path, edit)).status_code == 409
    stale = await request(
        owner,
        "POST",
        f"{path}/publish-help-draft",
        {**payload, "version": original + 1},
    )
    assert stale.status_code == 409
    assert stale.json()["code"] == "listing_version_conflict"
    past = await request(
        owner,
        "POST",
        f"{path}/publish-help-draft",
        {**payload, "actual_until": instant(clock.now())},
    )
    assert past.status_code == 422
    assert (await request(owner, "GET", path)).json()["status"] == "draft"

    responses = await asyncio.gather(
        *[
            request(owner, "POST", f"{path}/publish-help-draft", payload)
            for _ in range(2)
        ]
    )
    assert sorted(response.status_code for response in responses) == [200, 409]
    result = next(response.json() for response in responses if response.is_success)
    assert (result["id"], result["status"], result["version"]) == (
        str(draft_id),
        "active",
        original + 1,
    )
    assert result["help_location"] == "Library"
    assert parse_instant(result["expires_at"]) == until
    assert (await request(borrower, "GET", path)).status_code == 200
    assert (await request(owner, "DELETE", f"{path}/help-draft")).status_code == 409
    published_events = await owner.auth.db.scalar(
        select(func.count())
        .select_from(ListingEvent)
        .where(ListingEvent.listing_id == draft_id, ListingEvent.action == "published")
    )
    assert published_events == 1
    deadlines = await owner.auth.db.scalars(
        select(Deadline).where(Deadline.key == f"listing:{draft_id}")
    )
    assert [deadline.due_at for deadline in deadlines] == [until]


@pytest.mark.parametrize("with_photo", [False, True])
async def test_discard_private_help_draft_without_publishing(
    owner: Account, borrower: Account, places: Places, with_photo: bool
) -> None:
    draft = await private_help_draft(owner, places, with_photo=with_photo)
    original_version = draft.version
    draft_id = draft.id
    path = f"/{draft_id}"
    file_id = await owner.auth.db.scalar(
        select(File.id).where(File.listing_id == draft_id)
    )
    if not with_photo:
        result = await request(
            owner,
            "POST",
            f"{path}/publish-help-draft",
            draft_publication(draft, clock.now() + timedelta(days=1)),
        )
        assert result.status_code == 409
    assert (await request(borrower, "DELETE", f"{path}/help-draft")).status_code == 404
    assert (await request(owner, "DELETE", f"{path}/help-draft")).status_code == 204
    assert (await request(owner, "DELETE", f"{path}/help-draft")).status_code == 204
    for account in (borrower, owner):
        assert (await request(account, "GET", path)).status_code == 404
        assert (await request(account, "GET", f"{path}/photos")).status_code == 404
    mine = await request(owner, "GET", "/mine")
    assert all(row["id"] != str(draft_id) for row in mine.json()["items"])
    await owner.auth.db.refresh(draft)
    assert draft.status == ListingStatus.HIDDEN
    assert draft.version == original_version + 1
    assert draft.purged_at is not None
    assert draft.title == draft.description == ""
    if file_id is not None:
        detached = await owner.auth.db.get(File, file_id)
        assert detached is not None
        assert detached.listing_id is None


async def test_help_draft_publication_blocked_during_account_deletion(
    owner: Account, places: Places
) -> None:
    draft = await private_help_draft(owner, places)
    draft_id = draft.id
    payload = draft_publication(draft, clock.now() + timedelta(days=2))
    await owner.auth.db.execute(
        update(User)
        .where(User.id == draft.author_id)
        .values(deletion_due_at=clock.now() + timedelta(days=1))
    )
    await owner.auth.db.commit()
    blocked = await request(owner, "POST", f"/{draft_id}/publish-help-draft", payload)
    assert blocked.status_code == 403
    assert blocked.json()["code"] == "account_deletion_pending"
    assert (await request(owner, "GET", f"/{draft_id}")).json()["status"] == "draft"


async def test_help_draft_can_expire_while_waiting_to_publish(
    owner: Account, places: Places, monkeypatch: pytest.MonkeyPatch
) -> None:
    draft = await private_help_draft(owner, places)
    draft_id = draft.id
    quota = listing_api.publication_quota
    now = clock.now()
    until = now + timedelta(seconds=10)
    with time_machine.travel(now, tick=False) as clock_control:

        async def quota_after_wait(*args: Any) -> None:
            await quota(*args)
            clock_control.move_to(until + timedelta(seconds=1), tick=False)

        monkeypatch.setattr(listing_api, "publication_quota", quota_after_wait)
        blocked = await request(
            owner,
            "POST",
            f"/{draft_id}/publish-help-draft",
            draft_publication(draft, until),
        )
        assert blocked.status_code == 422
        assert blocked.json()["code"] == "help_deadline_invalid"
        still_private = await request(owner, "GET", f"/{draft_id}")
        assert still_private.json()["status"] == "draft"
        assert still_private.json()["expires_at"] is None
        assert (
            await owner.auth.db.scalar(
                select(Deadline).where(Deadline.key == f"listing:{draft_id}")
            )
            is None
        )


async def test_parallel_applications_all_stay_pending(
    owner: Account, places: Places
) -> None:
    listing = await help_request(owner)
    applicants = [await participant(owner.auth, places, i) for i in range(6)]
    responses = await asyncio.gather(
        *(respond(account, listing) for account in applicants)
    )
    assert [response.status_code for response in responses] == [201] * 6
    assert len({response.json()["id"] for response in responses}) == 6

    pending = await interactions(owner, listing, InteractionStatus.PENDING)
    assert len(pending) == 6
    assert all(interaction.slot is None for interaction in pending)
    assert not any(interaction.executor for interaction in pending)
    await reload(owner)
    row = await owner.auth.db.get(Listing, UUID(listing["id"]))
    assert row is not None
    assert row.status == ListingStatus.ACTIVE


async def test_author_sees_applications_as_reserve(
    owner: Account, borrower: Account, places: Places
) -> None:
    listing = await help_request(owner)
    second = await participant(owner.auth, places, 1)
    first_application = await respond_ok(borrower, listing)
    second_application = await respond_ok(second, listing)
    selected = await move(owner, listing, first_application, "accepted")
    assert selected.status_code == 200, selected.text
    assert selected.json()["status"] == "accepted"
    assert selected.json()["executor"] is True

    incoming = (await request(owner, "GET", f"/{listing['id']}/interactions")).json()[
        "items"
    ]
    statuses = {item["id"]: item for item in incoming}
    assert statuses[first_application["id"]]["status"] == "accepted"
    assert statuses[first_application["id"]]["executor"] is True
    assert statuses[second_application["id"]]["status"] == "pending"
    assert statuses[second_application["id"]]["executor"] is False

    # The selected executor holds the only slot even without concurrency.
    retry = await move(owner, listing, second_application, "accepted")
    assert retry.status_code == 409
    assert retry.json()["code"] == "listing_conflict"

    reserve = (await request(second, "GET", "/reservations/mine")).json()["items"]
    own = next(item for item in reserve if item["id"] == second_application["id"])
    assert own["status"] == "pending"
    assert own["executor"] is False
    assert own["listing"]["status"] == "busy"


@pytest.mark.parametrize("attempt", range(3))
async def test_parallel_selection_picks_exactly_one_executor(
    owner: Account, places: Places, attempt: int
) -> None:
    listing = await help_request(owner, title=f"Help {attempt}")
    applicants = [await participant(owner.auth, places, i) for i in range(2)]
    applications = [await respond_ok(account, listing) for account in applicants]
    responses = await asyncio.gather(
        *(move(owner, listing, application, "accepted") for application in applications)
    )
    assert sorted(response.status_code for response in responses) == [200, 409]
    for response in responses:
        if response.status_code == 409:
            assert response.headers["content-type"] == "application/problem+json"
            assert response.json()["code"] == "listing_conflict"

    accepted = await interactions(owner, listing, InteractionStatus.ACCEPTED)
    assert len(accepted) == 1
    assert accepted[0].executor is True
    pending = await interactions(owner, listing, InteractionStatus.PENDING)
    assert len(pending) == 1
    assert pending[0].executor is False


async def test_only_author_selects_the_executor(
    owner: Account, borrower: Account, staff: Account, places: Places
) -> None:
    listing = await help_request(owner)
    second = await participant(owner.auth, places, 1)
    own = await respond_ok(borrower, listing)
    other = await respond_ok(second, listing)
    for account, application in (
        (borrower, own),
        (second, other),
        (staff, other),
    ):
        response = await move(account, listing, application, "accepted")
        assert response.status_code == 403
        assert response.json()["code"] == "listing_forbidden"
    assert (await interactions(owner, listing, InteractionStatus.PENDING)) != []

    selected = await move(owner, listing, own, "accepted")
    assert selected.status_code == 200, selected.text
    assert selected.json()["executor"] is True


async def test_executor_refusal_returns_to_the_reserve(
    owner: Account, borrower: Account, staff: Account, places: Places
) -> None:
    listing = await help_request(owner, audience="community")
    second = Account(
        owner.auth,
        await owner.auth.login(email="reserve@university.example", first_name="Dana"),
    )
    assert (await second.put(moscow_profile(places))).status_code == 200
    visitor = await participant(owner.auth, places, 1)
    first = await respond_ok(borrower, listing)
    reserve = await respond_ok(second, listing)
    detail_path = f"/{listing['id']}"

    assert (await move(owner, listing, first, "accepted")).status_code == 200
    for account, expected_name in (
        (owner, first["participant_name"]),
        (borrower, first["participant_name"]),
        (second, None),
        (visitor, None),
        (staff, None),
    ):
        detail = await request(account, "GET", detail_path)
        assert detail.status_code == 200, detail.text
        assert detail.json()["status"] == "busy"
        assert detail.json()["help_executor_name"] == expected_name
        assert detail.headers["cache-control"] == "private, no-store"

    participation = (await request(borrower, "GET", "/reservations/mine")).json()
    assert participation["items"][0]["listing"].get("help_executor_name") is None

    refusal = await move(borrower, listing, first, "cancelled")
    assert refusal.status_code == 200, refusal.text
    assert refusal.json()["status"] == "cancelled"
    detail = await request(owner, "GET", detail_path)
    assert detail.json()["status"] == "active"
    assert detail.json()["help_executor_name"] is None

    await reload(owner)
    row = await owner.auth.db.get(Listing, UUID(listing["id"]))
    assert row is not None
    assert row.status == ListingStatus.ACTIVE
    waiting = await interactions(owner, listing, InteractionStatus.PENDING)
    assert [interaction.id for interaction in waiting] == [UUID(reserve["id"])]

    chosen = await move(owner, listing, reserve, "accepted")
    assert chosen.status_code == 200, chosen.text
    assert chosen.json()["status"] == "accepted"
    assert chosen.json()["executor"] is True
    assert reserve["participant_name"] != first["participant_name"]
    for account, expected_name in (
        (owner, reserve["participant_name"]),
        (second, reserve["participant_name"]),
        (borrower, None),
    ):
        detail = await request(account, "GET", detail_path)
        assert detail.status_code == 200, detail.text
        assert detail.json()["status"] == "busy"
        assert detail.json()["help_executor_name"] == expected_name
    accepted = await interactions(owner, listing, InteractionStatus.ACCEPTED)
    assert [interaction.id for interaction in accepted] == [UUID(reserve["id"])]


async def test_rejecting_a_reserve_keeps_the_executor_selected(
    owner: Account, borrower: Account, places: Places
) -> None:
    listing = await help_request(owner)
    second = await participant(owner.auth, places, 1)
    first = await respond_ok(borrower, listing)
    reserve = await respond_ok(second, listing)
    assert (await move(owner, listing, first, "accepted")).status_code == 200

    rejected = await move(owner, listing, reserve, "rejected")
    assert rejected.status_code == 200, rejected.text

    await reload(owner)
    row = await owner.auth.db.get(Listing, UUID(listing["id"]))
    assert row is not None
    assert row.status == ListingStatus.BUSY
    selected = await interactions(owner, listing, InteractionStatus.ACCEPTED)
    assert [interaction.id for interaction in selected] == [UUID(first["id"])]


async def test_deadline_closes_request_and_rejects_reserve(
    owner: Account, borrower: Account, places: Places
) -> None:
    now = clock.now()
    with time_machine.travel(now, tick=False):
        listing = await help_request(owner, actual_until=now + timedelta(hours=1))
        second = await participant(owner.auth, places, 1)
        first = await respond_ok(borrower, listing)
        reserve = await respond_ok(second, listing)

    with time_machine.travel(now + timedelta(hours=2), tick=False):
        assert await run_deadlines(owner) >= 1
        await reload(owner)
        row = await owner.auth.db.get(Listing, UUID(listing["id"]))
        assert row is not None
        assert row.status == ListingStatus.EXPIRED
        assert row.archived_at is not None
        for application in (first["id"], reserve["id"]):
            interaction = await owner.auth.db.get(Interaction, UUID(application))
            assert interaction is not None
            assert interaction.status == InteractionStatus.REJECTED

        events = list(
            await owner.auth.db.scalars(
                select(ListingEvent).where(
                    ListingEvent.listing_id == UUID(listing["id"])
                )
            )
        )
        assert [event.action for event in events].count("auto_rejected") == 2
        feed = (await request(owner, "GET", "?kind=help")).json()["items"]
        assert listing["id"] not in [item["id"] for item in feed]


async def test_deadline_keeps_request_with_an_executor(
    owner: Account, borrower: Account, places: Places
) -> None:
    now = clock.now()
    with time_machine.travel(now, tick=False):
        listing = await help_request(owner, actual_until=now + timedelta(hours=1))
        second = await participant(owner.auth, places, 1)
        first = await respond_ok(borrower, listing)
        reserve = await respond_ok(second, listing)
        assert (await move(owner, listing, first, "accepted")).status_code == 200

    with time_machine.travel(now + timedelta(hours=2), tick=False):
        assert await run_deadlines(owner) >= 1
        await reload(owner)
        row = await owner.auth.db.get(Listing, UUID(listing["id"]))
        assert row is not None
        assert row.status == ListingStatus.BUSY
        assert row.archived_at is None
        accepted = await interactions(owner, listing, InteractionStatus.ACCEPTED)
        assert [interaction.id for interaction in accepted] == [UUID(first["id"])]
        assert accepted[0].executor is True
        pending = await interactions(owner, listing, InteractionStatus.PENDING)
        assert [interaction.id for interaction in pending] == [UUID(reserve["id"])]


async def test_completion_rejects_the_reserve(
    owner: Account, borrower: Account, places: Places
) -> None:
    listing = await help_request(owner)
    second = await participant(owner.auth, places, 1)
    first = await respond_ok(borrower, listing)
    reserve = await respond_ok(second, listing)
    assert (await move(owner, listing, first, "accepted")).status_code == 200

    await reload(owner)
    db = owner.auth.db
    listing_row = await locked(db, UUID(listing["id"]))
    interaction_row = await db.get(Interaction, UUID(first["id"]))
    assert interaction_row is not None
    await transition(
        db, listing_row, interaction_row, InteractionStatus.COMPLETED, None
    )
    await db.commit()

    await reload(owner)
    completed_row = await db.get(Listing, UUID(listing["id"]))
    assert completed_row is not None
    assert completed_row.status == ListingStatus.COMPLETED
    finished = await db.get(Interaction, UUID(reserve["id"]))
    assert finished is not None
    assert finished.status == InteractionStatus.REJECTED
    event = await db.scalar(
        select(ListingEvent).where(
            ListingEvent.listing_id == UUID(listing["id"]),
            ListingEvent.action == "auto_rejected",
            ListingEvent.interaction_id == UUID(reserve["id"]),
        )
    )
    assert event is not None
    assert event.reason == "help_completed"


async def test_cancellation_rejects_the_reserve(
    owner: Account, borrower: Account, places: Places
) -> None:
    listing = await help_request(owner)
    second = await participant(owner.auth, places, 1)
    first = await respond_ok(borrower, listing)
    reserve = await respond_ok(second, listing)
    assert (await move(owner, listing, first, "accepted")).status_code == 200

    response = await request(
        owner,
        "POST",
        f"/{listing['id']}/cancel",
        {"reason": "I found another helper"},
    )
    assert response.status_code == 200, response.text
    assert response.json()["status"] == "cancelled"
    await reload(owner)
    rejected = await owner.auth.db.get(Interaction, UUID(reserve["id"]))
    assert rejected is not None
    assert rejected.status == InteractionStatus.REJECTED
    accepted = await owner.auth.db.get(Interaction, UUID(first["id"]))
    assert accepted is not None
    assert accepted.status == InteractionStatus.CANCELLED
    assert accepted.cancelled_by == "author"
    assert accepted.cancellation_reason == "I found another helper"


async def test_applications_are_limited_to_open_help_requests(
    owner: Account, borrower: Account, staff: Account
) -> None:
    giveaway = await request(
        owner,
        "POST",
        "/giveaways",
        {
            "category_id": await category(owner),
            "title": "A desk",
            "description": "Collect on campus",
        },
    )
    assert giveaway.status_code == 201, giveaway.text
    assert (await respond(borrower, giveaway.json())).status_code == 409
    assert (await respond(owner, await help_request(owner))).status_code == 403
    # Employees may apply only to requests open to the whole community.
    assert (await respond(staff, await help_request(owner))).status_code == 403
    community = await help_request(owner, audience="community")
    assert (await respond(staff, community)).status_code == 201

    listing = await help_request(owner)
    assert (await respond(borrower, listing)).status_code == 201
    duplicate = await respond(borrower, listing)
    assert duplicate.status_code == 409
    assert duplicate.json()["code"] == "listing_conflict"


async def test_help_mutations_accept_idempotency_keys(
    owner: Account, borrower: Account
) -> None:
    listing = await help_request(owner)
    key = str(uuid4())
    first = await respond(borrower, listing, key)
    assert first.status_code == 201, first.text
    replay = await respond(borrower, listing, key)
    assert replay.headers["Idempotent-Replayed"] == "true"
    assert replay.json() == first.json()

    path = f"/{listing['id']}/interactions/{first.json()['id']}/transition"
    key = str(uuid4())
    selected = await request(owner, "POST", path, {"status": "accepted"}, key)
    assert selected.status_code == 200, selected.text
    repeated = await request(owner, "POST", path, {"status": "accepted"}, key)
    assert repeated.headers["Idempotent-Replayed"] == "true"
    assert repeated.json() == selected.json()


async def test_database_allows_only_one_executor(
    owner: Account, borrower: Account
) -> None:
    listing = await help_request(owner)
    first = await respond_ok(borrower, listing)
    await owner.auth.db.execute(
        update(Interaction)
        .where(Interaction.id == UUID(first["id"]))
        .values(status="accepted", executor=True)
    )
    await owner.auth.db.commit()

    db = owner.auth.db
    db.add(
        Interaction(
            listing_id=UUID(listing["id"]),
            participant_id=UUID(owner.tokens["user"]["id"]),
            slot=None,
            status=InteractionStatus.ACCEPTED,
            executor=True,
        )
    )
    with pytest.raises(IntegrityError, match="uq_listing_one_executor"):
        await db.commit()
    await db.rollback()
    count = await db.scalar(
        select(func.count())
        .select_from(Interaction)
        .where(
            Interaction.listing_id == UUID(listing["id"]),
            Interaction.status == InteractionStatus.ACCEPTED,
        )
    )
    assert count == 1
