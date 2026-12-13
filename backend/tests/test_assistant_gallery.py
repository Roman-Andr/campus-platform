"""Synthetic ASGI flows for owner-only selection and gallery confirmation."""

import asyncio
from collections.abc import Sequence
from datetime import timedelta
from typing import Any
from uuid import UUID, uuid4

import pytest
import time_machine
from pydantic import SecretStr
from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.storage import Storage
from campus.core.web import ProblemError
from campus.modules.ai import photo_assignment
from campus.modules.ai.actions import action_catalog
from campus.modules.ai.gallery import EDIT_GALLERY
from campus.modules.ai.listing_edit import EDIT_LISTING
from campus.modules.files import File
from campus.modules.files import api as files_api
from campus.modules.files.service import replace_listing_photos
from campus.modules.listings import CONFLICT, Listing, ListingStatus
from tests.test_ai_gateway import offline as offline  # noqa: PLC0414
from tests.test_assistant import (
    URL,
    allow_actions,
    dialogue,
    headers_for,
    resolve,
    script,
)
from tests.test_assistant_conversations import create, turn
from tests.test_assistant_photo_attachment import approval, propose, work
from tests.test_assistant_photos import upload
from tests.test_identity import auth as auth  # noqa: PLC0414
from tests.test_listings import borrower as borrower  # noqa: PLC0414
from tests.test_listings import owner as owner  # noqa: PLC0414
from tests.test_listings import publish, request
from tests.test_profile import Account
from tests.test_profile import places as places  # noqa: PLC0414

CONFIRM = "confirm-gallery-edit"


async def _publish_gallery(owner: Account) -> tuple[dict[str, Any], list[str], UUID]:
    await allow_actions(owner)
    settings = owner.auth.app.state.settings
    owner.auth.app.state.settings = settings.model_copy(
        update={
            "s3_endpoint_url": "http://storage.invalid",
            "s3_access_key": SecretStr("synthetic-only"),
            "s3_secret_key": SecretStr("synthetic-only"),
        }
    )
    listing = await publish(owner)
    another = await publish(owner, title="Separate listing")
    files = [
        File(
            id=uuid4(),
            listing_id=UUID(target["id"]),
            owner_id=UUID(owner.tokens["user"]["id"]),
            key=f"synthetic/{uuid4()}",
            status="ready",
            purpose="listing_photo",
            position=position,
            upload_expires_at=clock.now() - timedelta(hours=1),
            expires_at=clock.now() + timedelta(days=1),
        )
        for target, position in [(listing, 0), (listing, 1), (listing, 2), (another, 0)]
    ]
    owner.auth.db.add_all(files)
    await owner.auth.db.commit()
    return listing, [str(file.id) for file in files[:3]], files[3].id


async def _selection(user: Account, card: dict[str, Any], ordered: list[str]) -> Any:
    return await user.auth.client.post(
        f"/api/v1/me/assistant/actions/{card['id']}/gallery-selection",
        headers=headers_for(user.headers),
        json={"file_ids": ordered},
    )


async def _state(owner: Account, listing_id: str) -> tuple[int, list[str]]:
    path = f"/{listing_id}"
    listing = await request(owner, "GET", path)
    photos = await request(owner, "GET", f"{path}/photos")
    assert listing.status_code == photos.status_code == 200
    return listing.json()["version"], [item["id"] for item in photos.json()["items"]]


async def test_selection_seals_without_mutation_then_confirmation_detaches_only_target(
    owner: Account, borrower: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    listing, before, other = await _publish_gallery(owner)
    script(monkeypatch, (EDIT_GALLERY, {"listing_id": listing["id"]}))
    [workspace] = (await dialogue(owner))["actions"]
    assert workspace["parameters"]["gallery"] == {"before": before}
    assert (await resolve(owner, workspace)).status_code == 404
    assert (await resolve(owner, workspace, CONFIRM)).status_code == 422
    assert (await _selection(borrower, workspace, before[1:])).status_code == 404
    assert (await resolve(borrower, workspace, CONFIRM)).status_code == 404
    original = await _state(owner, listing["id"])

    for invalid in ([before[0], before[0]], ["not-a-uuid"], [str(other)], before):
        assert (await _selection(owner, workspace, invalid)).status_code == 422
    wanted = [before[2], before[0]]
    competing = [before[1], before[0]]
    successes = await asyncio.gather(
        _selection(owner, workspace, wanted), _selection(owner, workspace, competing)
    )
    assert sorted(result.status_code for result in successes) == [200, 409]
    chosen = next(result.json() for result in successes if result.status_code == 200)
    after = chosen["parameters"]["gallery"]["after"]
    assert after in (wanted, competing)
    assert (await _selection(owner, workspace, after)).status_code == 200
    assert await _state(owner, listing["id"]) == original

    results = await asyncio.gather(
        resolve(owner, chosen, CONFIRM),
        owner.auth.client.post(
            f"/api/v1/me/assistant/actions/{chosen['id']}/{CONFIRM}",
            headers=headers_for(owner.headers),
            json={"file_ids": before},
        ),
    )
    assert all(result.status_code == 200 for result in results)
    assert all(result.json()["state"] == "executed" for result in results)
    assert await _state(owner, listing["id"]) == (original[0] + 1, after)
    detached = UUID(next(photo for photo in before if photo not in after))
    async with owner.auth.app.state.session_factory() as session:
        still_other = await session.get(File, other)
        removed = await session.get(File, detached)
        assert still_other is not None
        assert still_other.listing_id is not None
        assert removed is not None
        assert removed.status == "ready"
        assert removed.listing_id is None
        assert removed.position is None
        assert removed.expires_at > clock.now()


async def test_model_has_no_photo_id_parameter_and_cannot_open_foreign_gallery(
    owner: Account, borrower: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    await allow_actions(borrower)
    listing, before, _ = await _publish_gallery(owner)
    catalog = action_catalog(owner.auth.app.openapi())
    assert set(catalog[EDIT_GALLERY].schema["properties"]) == {"listing_id"}
    assert "set_listing_photos" not in catalog
    script(
        monkeypatch,
        (EDIT_GALLERY, {"listing_id": listing["id"], "file_ids": before[::-1]}),
    )
    assert (await dialogue(owner))["actions"] == []
    script(monkeypatch, (EDIT_GALLERY, {"listing_id": listing["id"]}))
    assert (await dialogue(borrower))["actions"] == []


async def test_concurrent_approved_galleries_apply_at_most_one(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    listing, before, _ = await _publish_gallery(owner)
    script(monkeypatch, (EDIT_GALLERY, {"listing_id": listing["id"]}))
    [first] = (await dialogue(owner))["actions"]
    [second] = (await dialogue(owner))["actions"]
    for card, after in [(first, before[::-1]), (second, before[1:])]:
        response = await _selection(owner, card, after)
        assert response.status_code == 200, response.text
    responses = await asyncio.gather(
        resolve(owner, first, CONFIRM), resolve(owner, second, CONFIRM)
    )
    assert sorted(response.status_code for response in responses) == [200, 409]
    rejected = next(response for response in responses if response.status_code == 409)
    assert rejected.json()["code"] == "assistant-gallery-changed"
    winner = next(
        response.json() for response in responses if response.status_code == 200
    )
    assert (await _state(owner, listing["id"]))[1] == winner["parameters"]["gallery"][
        "after"
    ]


async def test_domain_failure_rolls_back_detachment_and_order(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    listing, before, _ = await _publish_gallery(owner)
    script(monkeypatch, (EDIT_GALLERY, {"listing_id": listing["id"]}))
    [card] = (await dialogue(owner))["actions"]
    assert (await _selection(owner, card, before[1:])).status_code == 200
    original = await _state(owner, listing["id"])

    async def fail_after_writing(session: Any, *args: Any) -> None:
        await replace_listing_photos(session, *args)
        await session.flush()
        assert (
            await session.scalar(
                select(File.listing_id).where(File.id == UUID(before[0]))
            )
            is None
        )
        raise ProblemError(CONFLICT)

    monkeypatch.setattr(files_api, "replace_listing_photos", fail_after_writing)
    failed = await resolve(owner, card, CONFIRM)
    assert failed.status_code == 409, failed.text
    assert await _state(owner, listing["id"]) == original


async def test_owner_rechecked_after_selection_even_at_same_version(
    owner: Account, borrower: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    listing, before, _ = await _publish_gallery(owner)
    script(monkeypatch, (EDIT_GALLERY, {"listing_id": listing["id"]}))
    [card] = (await dialogue(owner))["actions"]
    assert (await _selection(owner, card, before[::-1])).status_code == 200
    original = await _state(owner, listing["id"])
    await owner.auth.db.execute(
        update(Listing)
        .where(Listing.id == UUID(listing["id"]))
        .values(author_id=UUID(borrower.tokens["user"]["id"]))
    )
    await owner.auth.db.commit()
    refused = await resolve(owner, card, CONFIRM)
    assert refused.status_code == 403, refused.text
    assert await _state(borrower, listing["id"]) == original


async def test_gallery_writes_use_the_original_named_conversation(
    owner: Account, borrower: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    listing, before, _ = await _publish_gallery(owner)
    first = await create(owner.auth, headers_for(owner.headers))
    alternate = await create(owner.auth, headers_for(owner.headers))
    foreign = await create(borrower.auth, headers_for(borrower.headers))
    script(monkeypatch, (EDIT_GALLERY, {"listing_id": listing["id"]}))
    [card] = (
        await turn(owner.auth, headers_for(owner.headers), "Edit gallery", first)
    )["actions"]
    default_history = await owner.auth.client.get(
        "/api/v1/me/assistant/messages", headers=owner.headers
    )
    assert default_history.status_code == 200, default_history.text
    assert default_history.json()["items"] == []
    default_id = default_history.json()["conversation_id"]
    assert default_id not in {first, alternate, foreign, None}
    root = f"/api/v1/me/assistant/actions/{card['id']}"
    target = before[::-1]

    async def post(user: Account, route: str, scope: str | None) -> Any:
        return await user.auth.client.post(
            f"{root}/{route}",
            headers=headers_for(user.headers),
            params={"conversation_id": scope} if scope is not None else {},
            json={"file_ids": target} if route == "gallery-selection" else None,
        )

    original = await _state(owner, listing["id"])
    for route in ("gallery-selection", CONFIRM):
        for scope in (None, default_id, alternate, foreign):
            assert (await post(owner, route, scope)).status_code == 404
        assert (await post(borrower, route, first)).status_code == 404
    assert (await post(owner, "confirm", first)).status_code == 404
    assert (await post(owner, "gallery-selection", first)).status_code == 200
    assert await _state(owner, listing["id"]) == original
    assert (await post(owner, CONFIRM, first)).status_code == 200
    assert await _state(owner, listing["id"]) == (original[0] + 1, target)


async def test_gallery_and_text_cards_use_disjoint_confirmations_and_one_version(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    listing, before, _ = await _publish_gallery(owner)
    title = "Renamed unchanged gallery listing"
    script(monkeypatch, (EDIT_GALLERY, {"listing_id": listing["id"]}))
    [gallery] = (await dialogue(owner, "Change the cover photo"))["actions"]
    script(monkeypatch, (EDIT_LISTING, {"listing_id": listing["id"], "title": title}))
    [text] = (await dialogue(owner, "Change the listing title"))["actions"]

    assert (await resolve(owner, gallery, "confirm-listing-edit")).status_code == 404
    assert (await resolve(owner, text, CONFIRM)).status_code == 404
    assert (await _selection(owner, text, before[::-1])).status_code == 404
    initial = await _state(owner, listing["id"])
    approved = await _selection(owner, gallery, before[::-1])
    assert approved.status_code == 200, approved.text
    assert await _state(owner, listing["id"]) == initial
    edited = await resolve(owner, text, "confirm-listing-edit")
    assert edited.status_code == 200, edited.text
    assert (await request(owner, "GET", f"/{listing['id']}")).json()["title"] == title
    stale = await resolve(owner, gallery, CONFIRM)
    assert stale.status_code == 409, stale.text
    assert stale.json()["code"] == "assistant-gallery-changed"
    assert await _state(owner, listing["id"]) == (initial[0] + 1, before)


@pytest.mark.parametrize("attachment_first", [False, True])
async def test_sealed_gallery_and_attachment_share_one_listing_version(
    owner: Account, monkeypatch: pytest.MonkeyPatch, *, attachment_first: bool
) -> None:
    listing, before, _ = await _publish_gallery(owner)
    listing_id = listing["id"]
    initial_version, initial_order = await _state(owner, listing_id)
    assert initial_order == before
    script(monkeypatch, (EDIT_GALLERY, {"listing_id": listing_id}))
    [gallery] = (await dialogue(owner, "Change the cover photo"))["actions"]
    selected = [before[2], before[0]]
    assert (await _selection(owner, gallery, selected)).status_code == 200
    source = await upload(owner)
    [photo] = (await propose(owner, listing_id, [source], monkeypatch))["actions"]
    conversation = (await owner.auth.client.get(URL, headers=owner.headers)).json()[
        "conversation_id"
    ]
    assert (
        await approval(owner, gallery["id"], source, conversation)
    ).status_code == 404
    assert (await resolve(owner, photo, CONFIRM)).status_code == 404
    assert (await resolve(owner, photo)).status_code == 404
    staged = await approval(owner, photo["id"], source, conversation)
    assert staged.status_code == 200, staged.text
    assert staged.json()["state"] == "confirmed"
    assert (await resolve(owner, photo, CONFIRM)).status_code == 404
    assert await _state(owner, listing_id) == (initial_version, before)

    copies: list[tuple[str, str]] = []

    def copy(_storage: Storage, source: str, target: str) -> None:
        copies.append((source, target))

    monkeypatch.setattr(Storage, "copy_photo_variant", copy)
    monkeypatch.setattr(
        photo_assignment, "get_settings", lambda: owner.auth.app.state.settings
    )
    if attachment_first:
        await work(owner, photo["id"])
        stale = await resolve(owner, gallery, CONFIRM)
        assert stale.status_code == 409, stale.text
        assert stale.json()["code"] == "assistant-gallery-changed"
        assert len(copies) == 2
        assert await _state(owner, listing_id) == (
            initial_version + 1,
            [*before, photo["id"]],
        )
    else:
        applied = await resolve(owner, gallery, CONFIRM)
        assert applied.status_code == 200, applied.text
        await work(owner, photo["id"])
        stale = await approval(owner, photo["id"], source, conversation)
        assert stale.status_code == 409, stale.text
        assert not copies
        assert await _state(owner, listing_id) == (initial_version + 1, selected)


@pytest.mark.parametrize(
    ("seconds_after", "expires_while_preparing"),
    [
        pytest.param(0, False, id="at-expiry"),
        pytest.param(1, False, id="after-expiry"),
        pytest.param(0, True, id="expires-before-copy"),
    ],
)
async def test_attachment_rechecks_expiry_before_copying(
    owner: Account,
    monkeypatch: pytest.MonkeyPatch,
    seconds_after: int,
    expires_while_preparing: bool,
) -> None:
    listing, before, _ = await _publish_gallery(owner)
    auth = owner.auth
    listing_id = listing["id"]
    row = await auth.db.get(Listing, UUID(listing_id))
    assert row is not None
    expires_at = clock.now() + timedelta(minutes=1)
    row.expires_at = expires_at
    await auth.db.commit()
    source = await upload(owner)
    [card] = (await propose(owner, listing_id, [source], monkeypatch))["actions"]
    conversation = (await auth.client.get(URL, headers=owner.headers)).json()[
        "conversation_id"
    ]
    staged = await approval(owner, card["id"], source, conversation)
    assert staged.json()["state"] == "confirmed"

    def refuse_copy(_storage: Storage, _source: str, _target: str) -> None:
        pytest.fail("Expired listings must not receive photo copies")

    monkeypatch.setattr(Storage, "copy_photo_variant", refuse_copy)
    monkeypatch.setattr(
        photo_assignment, "get_settings", lambda: auth.app.state.settings
    )
    initial = (
        expires_at - timedelta(seconds=1)
        if expires_while_preparing
        else expires_at + timedelta(seconds=seconds_after)
    )
    with time_machine.travel(initial, tick=False) as traveller:
        if expires_while_preparing:
            ready_photos = photo_assignment.ready_photos

            async def _expire_after_ready_photos(
                session: AsyncSession, owner_id: UUID, file_ids: Sequence[UUID]
            ) -> Sequence[File]:
                files = await ready_photos(session, owner_id, file_ids)
                traveller.move_to(expires_at)
                return files

            monkeypatch.setattr(
                photo_assignment, "ready_photos", _expire_after_ready_photos
            )
        await work(owner, card["id"])

    await auth.db.refresh(row)
    assert row.status == ListingStatus.ACTIVE
    assert await _state(owner, listing_id) == (listing["version"], before)
    refreshed = await auth.client.get(URL, headers=owner.headers)
    assert refreshed.json()["items"][0]["actions"][0]["state"] == "failed"
