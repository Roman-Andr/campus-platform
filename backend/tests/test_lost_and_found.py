"""Lost-and-found notices, private claims and return confirmation on PostgreSQL."""

import asyncio
from datetime import timedelta
from typing import Any
from uuid import UUID, uuid4

import httpx2
import pytest
import time_machine
from sqlalchemy import select

from campus.core import clock
from campus.modules.files import File
from campus.modules.listings import (
    Interaction,
    InteractionStatus,
    Listing,
    ListingStatus,
)
from tests.test_confirmation_code import confirm, issue
from tests.test_identity import Auth
from tests.test_listings import (
    auth,
    borrower,
    move,
    owner,
    places,
    request,
    schedule_meeting,
    staff,
)
from tests.test_listings_help import long_lived_test_access, participant, run_deadlines
from tests.test_no_show import mark
from tests.test_offline_qr import offline_body, offline_scan
from tests.test_profile import Account, Places
from tests.test_qr import Signer, register_key, scan, user_id

__all__ = ["auth", "borrower", "long_lived_test_access", "owner", "places", "staff"]

type Json = dict[str, Any]


def notice_data(direction: str = "found", category: str = "item") -> Json:
    return {
        "direction": direction,
        "category": category,
        "place": "Main library",
        "occurred_on": "2026-01-01",
        **(
            {"title": "Wool scarf", "description": "Grey scarf"}
            if category == "item"
            else {"document_type": "passport"}
        ),
    }


async def publish(account: Account, **changes: Any) -> Json:
    data = {**notice_data(), **changes}
    response = await request(account, "POST", "/lost-and-found", data)
    assert response.status_code == 201, response.text
    listing: Json = response.json()
    return listing


async def respond(
    account: Account,
    listing: Json,
    description: str | None = None,
    key: str | None = None,
) -> httpx2.Response:
    return await request(
        account,
        "POST",
        f"/{listing['id']}/lost-and-found/responses",
        {} if description is None else {"description": description},
        key,
    )


async def claim(
    account: Account, listing: Json, description: str = "Blue stitched label"
) -> Json:
    response = await respond(account, listing, description)
    assert response.status_code == 201, response.text
    interaction: Json = response.json()
    return interaction


def problem(response: httpx2.Response, status: int, code: str | None = None) -> None:
    assert response.status_code == status, response.text
    assert "application/problem+json" in response.headers["content-type"]
    if code is not None:
        assert response.json()["code"] == code


@pytest.mark.parametrize("direction", ["lost", "found"])
@pytest.mark.parametrize("category", ["item", "document"])
async def test_publish_and_search_notices(
    owner: Account, borrower: Account, direction: str, category: str
) -> None:
    data = notice_data(direction, category)
    key = str(uuid4())
    created = await request(owner, "POST", "/lost-and-found", data, key)
    replay = await request(owner, "POST", "/lost-and-found", data, key)
    assert created.status_code == replay.status_code == 201, created.text
    listing = created.json()
    assert replay.json()["id"] == listing["id"]
    assert listing["kind"] == "lost_and_found"
    expected = {
        field: data[field]
        for field in ("direction", "category", "place", "occurred_on")
    }
    if category == "document":
        expected["document_type"] = "passport"
        assert listing["title"] == "Passport"
        assert listing["description"] == "Main library"
    assert listing["lost_and_found_details"] == expected
    query = "Passport" if category == "document" else "scarf"
    feed = await request(borrower, "GET", f"?kind=lost_and_found&q={query}")
    assert feed.status_code == 200, feed.text
    assert [entry["id"] for entry in feed.json()["items"]] == [listing["id"]]


async def test_document_photos_and_public_description_are_forbidden(
    owner: Account,
) -> None:
    data = notice_data(category="document")
    photo_ids = [str(uuid4())]
    denied = await request(
        owner, "POST", "/lost-and-found", {**data, "photo_ids": photo_ids}
    )
    problem(denied, 422, "lost_and_found_document_photos_forbidden")
    denied = await request(
        owner,
        "POST",
        "/lost-and-found",
        {**data, "description": "Private document number"},
    )
    problem(denied, 422)
    created = await request(owner, "POST", "/lost-and-found", data)
    assert created.status_code == 201, created.text
    listing = created.json()
    denied = await request(
        owner, "PUT", f"/{listing['id']}/photos", {"file_ids": photo_ids}
    )
    problem(denied, 422, "lost_and_found_document_photos_forbidden")
    denied = await request(
        owner,
        "PATCH",
        f"/{listing['id']}",
        {
            "version": listing["version"],
            "title": "Passport",
            "description": "Private document number",
        },
    )
    problem(denied, 422)


async def test_item_photo_is_attached_in_the_publication_transaction(
    owner: Account,
) -> None:
    expiration = clock.now() + timedelta(hours=1)
    photo = File(
        owner_id=user_id(owner),
        key=f"test-photo/{uuid4()}",
        status="ready",
        expires_at=expiration,
        upload_expires_at=expiration,
    )
    db = owner.auth.db
    db.add(photo)
    await db.flush()
    photo_id = photo.id
    await db.commit()

    refused = await request(
        owner,
        "POST",
        "/lost-and-found",
        {**notice_data(category="document"), "photo_ids": [str(photo_id)]},
    )
    problem(refused, 422, "lost_and_found_document_photos_forbidden")
    listing = await publish(owner, photo_ids=[str(photo_id)])
    await db.refresh(photo)
    assert photo.listing_id == UUID(listing["id"])
    assert photo.position == 0


async def test_notice_validation_and_staff_audience(
    owner: Account, staff: Account
) -> None:
    for changes, code in [
        ({"occurred_on": "9999-01-01"}, "lost_and_found_date_invalid"),
        ({"place": " "}, "lost_and_found_place_invalid"),
        (
            {
                "place": "x"
                * (owner.auth.settings.listing_lost_found_place_max_length + 1)
            },
            "lost_and_found_place_invalid",
        ),
        ({"category": "document"}, "listing_content_invalid"),
    ]:
        response = await request(
            owner, "POST", "/lost-and-found", {**notice_data(), **changes}
        )
        problem(response, 422, code)
    problem(await request(staff, "POST", "/lost-and-found", notice_data()), 403)
    community = await publish(staff, audience="community")
    assert community["audience"] == "community"
    student_notice = await publish(owner)
    problem(await respond(staff, student_notice, "Scarf"), 403)
    open_notice = await publish(owner, audience="community")
    await claim(staff, open_notice)


async def test_claim_description_is_required_private_and_idempotent(
    owner: Account, borrower: Account, auth: Auth, places: Places
) -> None:
    other = await participant(auth, places, 1)
    listing = await publish(owner)
    for description in (
        None,
        "  ",
        "x" * (owner.auth.settings.listing_description_max_length + 1),
    ):
        problem(
            await respond(borrower, listing, description),
            422,
            "lost_and_found_claim_invalid",
        )
    problem(await respond(owner, listing, "I own it"), 403)
    key = str(uuid4())
    sent = await respond(borrower, listing, "  A stitched blue label  ", key)
    replay = await respond(borrower, listing, "  A stitched blue label  ", key)
    assert sent.status_code == replay.status_code == 201, sent.text
    interaction = sent.json()
    assert replay.json()["id"] == interaction["id"]
    assert interaction["claim_description"] == "A stitched blue label"
    problem(
        await respond(borrower, listing, "Different claim", key),
        422,
        "idempotency_key_reused",
    )
    problem(await respond(borrower, listing, "Duplicate"), 409)

    path = f"/{listing['id']}/interactions"
    rows = await request(owner, "GET", path)
    assert rows.json()["items"][0]["claim_description"] == "A stitched blue label"
    problem(await request(other, "GET", path), 403)
    public = await request(other, "GET", f"/{listing['id']}")
    assert "A stitched blue label" not in public.text
    own = await request(borrower, "GET", "/reservations/mine")
    assert own.json()["items"][0]["claim_description"] == "A stitched blue label"

    def chat_data(account: Account) -> Json:
        return {
            "listing_id": listing["id"],
            "interaction_id": interaction["id"],
            "recipient_id": str(user_id(account)),
        }

    chats = "/api/v1/chats"
    for sender, recipient, expected in [
        (owner, borrower, 201),
        (borrower, owner, 200),
        (other, owner, 404),
    ]:
        chat = await sender.auth.client.post(
            chats,
            json=chat_data(recipient),
            headers={**sender.headers, "Idempotency-Key": str(uuid4())},
        )
        assert chat.status_code == expected, chat.text


async def test_concurrent_choice_keeps_reserve_until_return(
    owner: Account, borrower: Account, auth: Auth, places: Places
) -> None:
    other = await participant(auth, places, 2)
    listing = await publish(owner)
    claims = [
        (borrower, await claim(borrower, listing)),
        (other, await claim(other, listing)),
    ]
    results = await asyncio.gather(
        *(move(owner, listing, application, "accepted") for _, application in claims)
    )
    assert sorted(response.status_code for response in results) == [200, 409]
    selected, reserve = sorted(
        zip(claims, results, strict=True), key=lambda row: row[1].status_code
    )
    (winner, accepted), _ = selected
    (waiting, pending), refused = reserve
    problem(refused, 409)
    path = f"/{listing['id']}/interactions"
    incoming = (await request(owner, "GET", path)).json()["items"]
    assert {(row["id"], row["status"], row["executor"]) for row in incoming} == {
        (accepted["id"], "accepted", True),
        (pending["id"], "pending", False),
    }
    problem(await move(waiting, listing, pending, "accepted"), 403)
    problem(await move(owner, listing, accepted, "cancelled"), 403)
    assert (await move(winner, listing, accepted, "cancelled")).status_code == 200
    assert (await request(owner, "GET", f"/{listing['id']}")).json()[
        "status"
    ] == "active"
    assert (await move(owner, listing, pending, "accepted")).status_code == 200
    code = await issue(owner, listing, pending)
    assert code.status_code == 200, code.text
    result = await confirm(waiting, listing, pending, code.json()["code"])
    assert result.status_code == 200, result.text
    assert result.json()["status"] == "completed"
    assert (await request(owner, "GET", f"/{listing['id']}")).json()[
        "status"
    ] == "completed"


async def test_lost_notice_return_uses_qr_and_cannot_be_reviewed(
    owner: Account, borrower: Account, auth: Auth, places: Places
) -> None:
    other = await participant(auth, places, 3)
    listing = await publish(owner, direction="lost")
    problem(await respond(borrower, listing, "Unexpected content"), 422)
    first = await respond(borrower, listing)
    second = await respond(other, listing)
    assert first.status_code == second.status_code == 201, first.text
    selected, reserve = first.json(), second.json()
    signer = Signer.generate()
    assert (await register_key(owner, signer)).status_code == 200
    qr = signer.body(listing["id"], selected["id"], user_id(owner))
    problem(await scan(borrower, listing, selected, qr), 409)
    assert (await move(owner, listing, selected, "accepted")).status_code == 200
    path = f"/{listing['id']}/interactions/{selected['id']}"
    problem(await request(owner, "POST", path + "/no-meeting/confirmations"), 409)
    problem(await scan(other, listing, selected, qr), 403)
    fresh_qr = signer.body(listing["id"], selected["id"], user_id(owner))
    assert (await scan(borrower, listing, selected, fresh_qr)).status_code == 200
    assert (await request(owner, "GET", f"/{listing['id']}")).json()[
        "status"
    ] == "completed"
    incoming = (await request(owner, "GET", f"/{listing['id']}/interactions")).json()
    assert {row["id"]: row["status"] for row in incoming["items"]} == {
        selected["id"]: "completed",
        reserve["id"]: "rejected",
    }
    for account in (owner, borrower):
        state = await request(account, "GET", path + "/review")
        assert state.json()["can_review"] is False
        problem(
            await request(account, "POST", path + "/review", {"rating": 5}),
            409,
            "review_unavailable",
        )


async def test_public_transition_role_and_state_matrix(
    owner: Account, borrower: Account, auth: Auth, places: Places
) -> None:
    other = await participant(auth, places, 4)
    listing = await publish(owner)
    interaction = await claim(borrower, listing)
    path = f"/{listing['id']}/interactions/{interaction['id']}/transition"
    assert (
        await request(other, "POST", path, {"status": "accepted"})
    ).status_code == 403
    allowed_roles = {
        (InteractionStatus.PENDING, InteractionStatus.ACCEPTED): "author",
        (InteractionStatus.PENDING, InteractionStatus.REJECTED): "author",
        (InteractionStatus.PENDING, InteractionStatus.CANCELLED): "participant",
        (InteractionStatus.ACCEPTED, InteractionStatus.CANCELLED): "participant",
        (InteractionStatus.ACCEPTED, InteractionStatus.COMPLETED): "system",
        (InteractionStatus.ACCEPTED, InteractionStatus.NO_SHOW): "system",
        (InteractionStatus.NO_SHOW, InteractionStatus.COMPLETED): "system",
    }
    db = owner.auth.db
    for initial in InteractionStatus:
        for target in InteractionStatus:
            for role, account in (("author", owner), ("participant", borrower)):
                await db.rollback()
                row = await db.get(
                    Interaction, UUID(interaction["id"]), populate_existing=True
                )
                notice = await db.get(
                    Listing, UUID(listing["id"]), populate_existing=True
                )
                assert row is not None
                assert notice is not None
                row.status = initial
                row.executor = initial == InteractionStatus.ACCEPTED
                row.cancelled_by = row.cancellation_reason = None
                row.late_cancelled = False
                notice.status = (
                    ListingStatus.BUSY if row.executor else ListingStatus.ACTIVE
                )
                notice.archived_at = None
                await db.commit()

                response = await request(account, "POST", path, {"status": target})
                permitted = allowed_roles.get((initial, target))
                if permitted == role:
                    assert response.status_code == 200, response.text
                    assert response.json()["status"] == target
                else:
                    problem(response, 409 if permitted is None else 403)


@pytest.mark.parametrize("replace", [False, True])
async def test_late_qr_after_no_show_respects_current_selection(
    owner: Account, borrower: Account, auth: Auth, places: Places, replace: bool
) -> None:
    other = await participant(auth, places, 5)
    now = clock.now()
    meeting = now + timedelta(hours=2)
    signer = Signer.generate()
    with time_machine.travel(now, tick=False):
        listing = await publish(owner)
        interaction = await claim(borrower, listing)
        reserve = await claim(other, listing)
        assert (await move(owner, listing, interaction, "accepted")).status_code == 200
        await schedule_meeting(owner, borrower, listing, interaction, meeting)
        assert (await register_key(owner, signer)).status_code == 200
    qr = offline_body(
        signer,
        listing["id"],
        interaction["id"],
        user_id(owner),
        issued_at=meeting + timedelta(hours=23),
    )
    with time_machine.travel(meeting + timedelta(hours=24, minutes=10), tick=False):
        assert (
            await mark(owner, listing, interaction, "Did not come")
        ).status_code == 200
        if replace:
            assert (await move(owner, listing, reserve, "accepted")).status_code == 200
        response = await offline_scan(borrower, listing, interaction, qr)
        if replace:
            problem(response, 409)
        else:
            assert response.status_code == 200, response.text
        current = await request(owner, "GET", f"/{listing['id']}")
        assert current.json()["status"] == ("busy" if replace else "completed")


async def test_expiry_rejects_reserve_but_allows_selected_return(
    owner: Account, borrower: Account, auth: Auth, places: Places
) -> None:
    other = await participant(auth, places, 6)
    auth.settings = auth.settings.model_copy(
        update={"listing_lifetime": timedelta(minutes=5)}
    )
    auth.app.state.settings = auth.settings
    now = clock.now()
    with time_machine.travel(now, tick=False):
        listing = await publish(owner)
        selected = await claim(borrower, listing)
        reserve = await claim(other, listing)
        assert (await move(owner, listing, selected, "accepted")).status_code == 200
    with time_machine.travel(now + timedelta(minutes=6), tick=False):
        await run_deadlines(owner)
        await auth.db.rollback()
        rows = await auth.db.scalars(
            select(Interaction).where(Interaction.listing_id == UUID(listing["id"]))
        )
        assert {str(row.id): row.status for row in rows} == {
            selected["id"]: "accepted",
            reserve["id"]: "rejected",
        }
        code = await issue(owner, listing, selected)
        assert code.status_code == 200, code.text
        response = await confirm(borrower, listing, selected, code.json()["code"])
        assert response.status_code == 200, response.text
        current = await request(owner, "GET", f"/{listing['id']}")
        assert current.json()["status"] == "completed"
