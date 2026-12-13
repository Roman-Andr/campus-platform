"""A confirmed private photo draft never publishes or overwrites a listing."""

import asyncio
from datetime import timedelta
from typing import Any
from uuid import UUID

import pytest
from pydantic import SecretStr
from sqlalchemy import func, select, update

from campus.core import clock
from campus.core.deadlines import Deadline
from campus.core.outbox import OutboxMessage
from campus.core.storage import Storage
from campus.modules.ai import photo_assignment
from campus.modules.ai.photo_assignment import ATTACH_JOB, HELP_PHOTO_DRAFT, PHOTO_DRAFT
from campus.modules.files import File
from campus.modules.identity import User
from campus.modules.listings import Listing, ListingEvent
from tests.test_assistant import URL, allow_actions, configure, headers_for, script
from tests.test_assistant_photo_attachment import approval as confirm_existing
from tests.test_assistant_photo_attachment import work
from tests.test_assistant_photos import photo_message, storage_config, upload
from tests.test_listings import auth, borrower, owner, places, publish, request
from tests.test_profile import Account

__all__ = ["auth", "borrower", "owner", "places"]


async def approval(
    account: Account,
    action: str,
    photo: str,
    conversation: str,
    *,
    help_draft: bool = False,
) -> Any:
    endpoint = "confirm-help-photo-draft" if help_draft else "confirm-photo-draft"
    return await account.auth.client.post(
        f"/api/v1/me/assistant/actions/{action}/{endpoint}",
        headers=headers_for(account.headers),
        json={"photo_id": photo, "conversation_id": conversation},
    )


async def proposal(
    account: Account,
    photo: str,
    monkeypatch: pytest.MonkeyPatch,
    *,
    help_draft: bool = False,
) -> tuple[dict[str, Any], str]:
    await allow_actions(account)
    configure(
        account.auth,
        ai_daily_tokens=500_000,
        ai_timeout=45.0,
        s3_endpoint_url="http://storage.test",
        s3_access_key=SecretStr("test-key"),
        s3_secret_key=SecretStr("test-secret"),
    )
    operation = HELP_PHOTO_DRAFT if help_draft else PHOTO_DRAFT
    script(monkeypatch, (operation, {"title": "Lamp", "description": "Free lamp"}))
    prompt = (
        "Draft a help request with it" if help_draft else "Draft a giveaway with it"
    )
    exchange = await photo_message(
        account.auth, headers_for(account.headers), [photo], prompt
    )
    [card] = exchange["actions"]
    history = await account.auth.client.get(URL, headers=account.headers)
    return card, history.json()["conversation_id"]


async def test_help_photo_draft_remains_private_until_separate_publication(
    owner: Account, borrower: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    db = owner.auth.db
    storage_config(owner.auth)
    photo = await upload(owner)
    card, thread = await proposal(owner, photo, monkeypatch, help_draft=True)
    assert card["operation"] == HELP_PHOTO_DRAFT
    assert card["state"] == "proposed"
    assert await db.scalar(select(func.count()).select_from(Listing)) == 0
    assert (await approval(owner, card["id"], photo, thread)).status_code == 404
    assert (
        await approval(borrower, card["id"], photo, thread, help_draft=True)
    ).status_code == 404
    other = str(UUID(int=1))
    assert (
        await approval(owner, card["id"], other, thread, help_draft=True)
    ).status_code == 404
    first, duplicate = await asyncio.gather(
        approval(owner, card["id"], photo, thread, help_draft=True),
        approval(owner, card["id"], photo, thread, help_draft=True),
    )
    assert first.status_code == duplicate.status_code == 200, first.text
    assert first.json() == duplicate.json()
    assert first.json()["state"] == "confirmed"
    path = f"/{first.json()['target_id']}"
    ident = UUID(first.json()["target_id"])
    assert await db.scalar(select(func.count()).select_from(Listing)) == 1
    assert (
        await db.scalar(
            select(func.count())
            .select_from(OutboxMessage)
            .where(OutboxMessage.topic == ATTACH_JOB)
        )
        == 1
    )
    assert (
        await db.scalar(select(Deadline.id).where(Deadline.key == f"listing:{ident}"))
        is None
    )
    assert list(
        await db.scalars(
            select(ListingEvent.action).where(ListingEvent.listing_id == ident)
        )
    ) == ["draft_created"]
    assert (await request(borrower, "GET", path)).status_code == 404
    assert (await request(borrower, "GET", f"{path}/photos")).status_code == 404
    assert (await request(owner, "POST", f"{path}/publish")).status_code == 409
    cancellation = await request(owner, "GET", f"{path}/cancellation")
    assert cancellation.status_code == 200, cancellation.text
    assert cancellation.json()["can_cancel"] is False

    copied: list[str] = []

    def copy(_storage: Storage, source: str, _destination: str) -> None:
        copied.append(source.rsplit("/", 1)[1])

    monkeypatch.setattr(Storage, "copy_photo_variant", copy)
    monkeypatch.setattr(
        photo_assignment, "get_settings", lambda: owner.auth.app.state.settings
    )
    await work(owner, card["id"])
    await work(owner, card["id"], attempt=2)
    assert copied == ["photo", "preview"]
    final = await approval(owner, card["id"], photo, thread, help_draft=True)
    assert final.json()["state"] == "executed"
    draft = (await request(owner, "GET", path)).json()
    assert final.json()["parameters"]["listing_version"] == draft["version"]
    assert (draft["kind"], draft["status"], draft["expires_at"]) == (
        "help",
        "draft",
        None,
    )
    photos = (await request(owner, "GET", f"{path}/photos")).json()["items"]
    assert [item["id"] for item in photos] == [card["id"]]

    categories = (await request(owner, "GET", "/categories")).json()["items"]
    publication = await request(
        owner,
        "POST",
        f"{path}/publish-help-draft",
        {
            "version": draft["version"],
            "title": "Need a hand",
            "description": "Help carry a lamp",
            "category_id": categories[0]["id"],
            "actual_until": (clock.now() + timedelta(days=1)).isoformat(),
        },
    )
    assert publication.status_code == 200, publication.text
    assert publication.json()["status"] == "active"
    public_photos = (await request(borrower, "GET", f"{path}/photos")).json()["items"]
    assert [item["id"] for item in public_photos] == [card["id"]]


async def test_discarded_help_draft_cannot_receive_late_attachment(
    owner: Account, borrower: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    storage_config(owner.auth)
    photo = await upload(owner)
    card, thread = await proposal(owner, photo, monkeypatch, help_draft=True)
    confirmed = await approval(owner, card["id"], photo, thread, help_draft=True)
    assert confirmed.status_code == 200, confirmed.text
    path = f"/{confirmed.json()['target_id']}"
    assert (await request(owner, "DELETE", f"{path}/help-draft")).status_code == 204

    def copy(_storage: Storage, _source: str, _destination: str) -> None:
        pytest.fail("A discarded draft must not receive a storage copy")

    monkeypatch.setattr(Storage, "copy_photo_variant", copy)
    monkeypatch.setattr(
        photo_assignment, "get_settings", lambda: owner.auth.app.state.settings
    )
    await work(owner, card["id"])
    final = await approval(owner, card["id"], photo, thread, help_draft=True)
    assert final.status_code == 409, final.text
    assert final.json()["code"] == photo_assignment.ATTACH_FAILED.code
    history = await owner.auth.client.get(URL, headers=owner.headers)
    assert history.status_code == 200, history.text
    [failed] = history.json()["items"][0]["actions"]
    assert failed["id"] == card["id"]
    assert failed["state"] == "failed"
    assert (await request(owner, "GET", path)).status_code == 404
    assert (await request(borrower, "GET", f"{path}/photos")).status_code == 404


async def test_confirmed_photo_draft_stays_private(
    owner: Account, borrower: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    db = owner.auth.db
    storage_config(owner.auth)
    original = await publish(owner, title="Earlier draft", draft=True)
    photo = await upload(owner)
    card, conversation = await proposal(owner, photo, monkeypatch)
    assert card["state"] == "proposed"
    assert card["target_label"] == "Lamp"
    assert card["parameters"]["text"] == "Free lamp"
    assert card["parameters"]["photo_id"] == photo
    assert await db.scalar(select(func.count()).select_from(Listing)) == 1
    assert await db.get(File, UUID(card["id"])) is None
    assert (
        await approval(borrower, card["id"], photo, conversation)
    ).status_code == 404

    legacy = await owner.auth.client.post(
        f"/api/v1/me/assistant/actions/{card['id']}/confirm",
        headers=headers_for(owner.headers),
        params={"conversation_id": conversation},
    )
    assert legacy.status_code == 404
    assert (
        await confirm_existing(owner, card["id"], photo, conversation)
    ).status_code == 404

    first, second = await asyncio.gather(
        approval(owner, card["id"], photo, conversation),
        approval(owner, card["id"], photo, conversation),
    )
    assert first.status_code == second.status_code == 200, first.text
    assert first.json() == second.json()
    assert first.json()["state"] == "confirmed"
    assert (
        await db.scalar(
            select(func.count())
            .select_from(OutboxMessage)
            .where(OutboxMessage.topic == ATTACH_JOB)
        )
        == 1
    )
    listing_id = first.json()["target_id"]
    assert listing_id not in {original["id"], card["id"]}
    assert await db.scalar(select(func.count()).select_from(Listing)) == 2
    assert (await request(borrower, "GET", f"/{listing_id}")).status_code == 404

    copied: list[tuple[str, str]] = []

    def copy(_storage: Storage, source: str, destination: str) -> None:
        copied.append((source, destination))

    monkeypatch.setattr(Storage, "copy_photo_variant", copy)
    monkeypatch.setattr(
        photo_assignment, "get_settings", lambda: owner.auth.app.state.settings
    )
    await work(owner, card["id"])
    await work(owner, card["id"], attempt=2)
    assert [path.rsplit("/", 1)[1] for path, _ in copied] == ["photo", "preview"]
    refreshed = await approval(owner, card["id"], photo, conversation)
    assert refreshed.json()["state"] == "executed"
    assert (
        await confirm_existing(owner, card["id"], photo, conversation)
    ).status_code == 404
    result = (await request(owner, "GET", f"/{listing_id}")).json()
    assert result["status"] == "draft"
    assert result["title"] == "Lamp"
    assert (await request(borrower, "GET", f"/{listing_id}")).status_code == 404
    photos = await request(owner, "GET", f"/{listing_id}/photos")
    assert [file["id"] for file in photos.json()["items"]] == [card["id"]]
    unchanged = (await request(owner, "GET", f"/{original['id']}")).json()
    assert unchanged["title"] == "Earlier draft"

    assert (await request(borrower, "GET", f"/{listing_id}/photos")).status_code == 404


async def test_expired_source_rolls_back_draft_creation(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    db = owner.auth.db
    storage_config(owner.auth)
    photo = await upload(owner)
    card, conversation = await proposal(owner, photo, monkeypatch)
    await db.execute(
        update(File).where(File.id == UUID(photo)).values(expires_at=clock.now())
    )
    await db.commit()
    response = await approval(owner, card["id"], photo, conversation)
    assert response.status_code == 404
    assert await db.scalar(select(func.count()).select_from(Listing)) == 0
    assert await db.get(File, UUID(card["id"])) is None


async def test_changed_draft_never_receives_the_queued_photo(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    storage_config(owner.auth)
    photo = await upload(owner)
    card, conversation = await proposal(owner, photo, monkeypatch)
    confirmed = await approval(owner, card["id"], photo, conversation)
    listing_id = confirmed.json()["target_id"]
    listing = (await request(owner, "GET", f"/{listing_id}")).json()
    updated = await request(
        owner,
        "PATCH",
        f"/{listing_id}",
        {
            "version": listing["version"],
            "title": "Edited first",
            "description": listing["description"],
        },
    )
    assert updated.status_code == 200, updated.text

    def no_copy(_storage: Storage, _source: str, _target: str) -> None:
        pytest.fail("The draft version changed and must not receive a queued photo")

    monkeypatch.setattr(Storage, "copy_photo_variant", no_copy)
    await work(owner, card["id"])
    refreshed = await owner.auth.client.get(URL, headers=owner.headers)
    assert refreshed.json()["items"][0]["actions"][0]["state"] == "failed"
    photos = await request(owner, "GET", f"/{listing_id}/photos")
    assert photos.json()["items"] == []


async def test_worker_never_replaces_existing_draft_gallery(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    storage_config(owner.auth)
    photo = await upload(owner)
    card, conversation = await proposal(owner, photo, monkeypatch)
    confirmed = await approval(owner, card["id"], photo, conversation)
    assert confirmed.status_code == 200, confirmed.text
    listing_id = confirmed.json()["target_id"]
    other = UUID(await upload(owner))
    async with owner.auth.app.state.session_factory.begin() as session:
        file = await session.get(File, other)
        assert file is not None
        file.purpose = "listing_photo"
        file.listing_id = UUID(listing_id)
        file.position = 0
        # Same version: the empty-gallery check itself must cause refusal.

    def no_copy(_storage: Storage, _source: str, _target: str) -> None:
        pytest.fail("The worker must never copy into a nonempty fresh draft.")

    monkeypatch.setattr(Storage, "copy_photo_variant", no_copy)
    await work(owner, card["id"])
    history = await owner.auth.client.get(URL, headers=owner.headers)
    assert history.json()["items"][0]["actions"][0]["state"] == "failed"
    gallery = await request(owner, "GET", f"/{listing_id}/photos")
    assert [row["id"] for row in gallery.json()["items"]] == [str(other)]


async def test_pending_deletion_blocks_replay_of_confirmed_private_draft(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    storage_config(owner.auth)
    photo = await upload(owner)
    card, conversation = await proposal(owner, photo, monkeypatch)
    initial = await approval(owner, card["id"], photo, conversation)
    assert initial.status_code == 200, initial.text
    assert initial.json()["state"] == "confirmed"
    await owner.auth.db.execute(
        update(User)
        .where(User.id == UUID(owner.tokens["user"]["id"]))
        .values(deletion_due_at=clock.now() + timedelta(hours=1))
    )
    await owner.auth.db.commit()
    replay = await approval(owner, card["id"], photo, conversation)
    assert replay.status_code == 403, replay.text
    assert replay.json()["code"] == "account_deletion_pending"
    assert await owner.auth.db.scalar(select(func.count()).select_from(Listing)) == 1
