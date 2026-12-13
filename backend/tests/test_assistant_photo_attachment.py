"""Confirmed assistant attachment is separate from private chat retention."""

from datetime import timedelta
from typing import Any
from uuid import UUID, uuid4

import pytest
from pydantic import SecretStr
from sqlalchemy import func, select, update

from campus.core import clock
from campus.core.jobs import JobInfo
from campus.core.outbox import OutboxMessage
from campus.core.storage import Storage
from campus.modules.ai import photo_assignment
from campus.modules.ai.listing_edit import EDIT_LISTING
from campus.modules.ai.models import AssistantTurn
from campus.modules.ai.photo_assignment import (
    ATTACH_JOB,
    ATTACH_PHOTO,
    apply_attachment,
)
from campus.modules.files import ASSISTANT_PHOTO, File
from campus.modules.identity import User
from campus.modules.listings import Listing, ListingStatus
from tests.test_assistant import (
    URL,
    allow_actions,
    configure,
    dialogue,
    headers_for,
    resolve,
    script,
)
from tests.test_assistant_photos import photo_message, storage_config, upload
from tests.test_listings import auth, borrower, owner, places, publish
from tests.test_listings_help import help_request
from tests.test_listings_skills import publish_skill
from tests.test_profile import Account

__all__ = ["auth", "borrower", "owner", "places"]


async def propose(
    account: Account,
    listing_id: str,
    photos: list[str],
    monkeypatch: pytest.MonkeyPatch,
    *,
    conversation_id: str | None = None,
) -> dict[str, Any]:
    await allow_actions(account)
    configure(
        account.auth,
        ai_daily_tokens=500_000,
        ai_timeout=45.0,
        s3_endpoint_url="http://storage.test",
        s3_access_key=SecretStr("test-key"),
        s3_secret_key=SecretStr("test-secret"),
    )
    script(monkeypatch, (ATTACH_PHOTO, {"listing_id": listing_id}))
    return await photo_message(
        account.auth,
        headers_for(account.headers),
        photos,
        "Attach this photo to my listing",
        conversation_id=conversation_id,
    )


async def approval(
    account: Account, action: str, photo: str, conversation_id: str
) -> Any:
    return await account.auth.client.post(
        f"/api/v1/me/assistant/actions/{action}/confirm-photo",
        headers=headers_for(account.headers),
        json={"photo_id": photo, "conversation_id": conversation_id},
    )


async def work(account: Account, action: str, attempt: int = 1) -> None:
    job = await account.auth.db.scalar(
        select(OutboxMessage).where(
            OutboxMessage.topic == ATTACH_JOB,
            OutboxMessage.payload["action_id"].as_string() == action,
        )
    )
    assert job is not None
    await apply_attachment(
        account.auth.db, JobInfo(job.id, job.topic, job.payload, attempt)
    )
    await account.auth.db.commit()


@pytest.mark.parametrize("kind", ["giveaway", "help", "skill"])
async def test_confirmed_photo_copy_retries_and_survives_chat_clear(  # noqa: PLR0915 - end-to-end authorization, retry, and retention
    owner: Account, borrower: Account, monkeypatch: pytest.MonkeyPatch, kind: str
) -> None:
    auth = owner.auth
    storage_config(auth)
    if kind == "skill":
        listing = await publish_skill(owner)
        assert listing["expires_at"] is None
    elif kind == "help":
        listing = await help_request(owner)
    else:
        listing = await publish(owner)
    photo = await upload(owner)
    exchange = await propose(owner, listing["id"], [photo], monkeypatch)
    [card] = exchange["actions"]
    action = card["id"]
    assert card["parameters"]["photo_id"] == photo
    assert card["target_id"] == listing["id"]
    assert card["state"] == "proposed"

    conversation = (await auth.client.get(URL, headers=owner.headers)).json()[
        "conversation_id"
    ]
    wrong = await approval(owner, action, str(uuid4()), conversation)
    assert wrong.status_code == 404
    outsider = await approval(borrower, action, photo, conversation)
    assert outsider.status_code == 404
    legacy = await auth.client.post(
        f"/api/v1/me/assistant/actions/{action}/confirm",
        headers=headers_for(owner.headers),
    )
    assert legacy.status_code == 404
    confirmed = await approval(owner, action, photo, conversation)
    assert confirmed.status_code == 200, confirmed.text
    assert confirmed.json()["state"] == "confirmed"
    replay = await approval(owner, action, photo, conversation)
    assert replay.json()["state"] == "confirmed"
    assert (
        await auth.db.scalar(
            select(func.count())
            .select_from(OutboxMessage)
            .where(OutboxMessage.topic == ATTACH_JOB)
        )
        == 1
    )
    destination = await auth.db.get(File, UUID(action))
    assert destination is not None
    assert destination.listing_id is None
    assert destination.status == "pending"

    copied: set[tuple[str, str]] = set()
    fail = True

    def copy(_storage: Storage, source: str, target: str) -> None:
        if fail and source.endswith("/preview"):
            raise RuntimeError("temporary storage outage")
        copied.add((source, target))

    monkeypatch.setattr(Storage, "copy_photo_variant", copy)
    monkeypatch.setattr(
        photo_assignment, "get_settings", lambda: auth.app.state.settings
    )
    with pytest.raises(RuntimeError, match="temporary storage outage"):
        await work(owner, action)
    await auth.db.rollback()
    after_failure = await approval(owner, action, photo, conversation)
    assert after_failure.json()["state"] == "confirmed"
    fail = False
    await work(owner, action, attempt=2)
    await work(owner, action, attempt=2)
    assert len(copied) == 2
    assert {source.split("/")[-1] for source, _ in copied} == {"photo", "preview"}
    done = await approval(owner, action, photo, conversation)
    assert done.json()["state"] == "executed"
    auth.db.expire_all()
    destination = await auth.db.get(File, UUID(action))
    assert destination is not None
    assert str(destination.listing_id) == listing["id"]
    assert destination.purpose == "listing_photo"

    response = await auth.client.delete(URL, headers=headers_for(owner.headers))
    assert response.status_code == 204
    auth.db.expire_all()
    original = await auth.db.get(File, UUID(photo))
    assert original is not None
    assert original.purpose == ASSISTANT_PHOTO
    assert original.status == "rejected"
    surviving = await auth.db.get(File, UUID(action))
    assert surviving is not None
    assert surviving.status == "ready"
    assert str(surviving.listing_id) == listing["id"]
    photos = await auth.client.get(
        f"/api/v1/listings/{listing['id']}/photos", headers=owner.headers
    )
    assert [item["id"] for item in photos.json()["items"]] == [action]


@pytest.mark.parametrize("cancelled", [False, True])
async def test_multiple_photos_and_stale_listing_are_not_applied(
    owner: Account, monkeypatch: pytest.MonkeyPatch, cancelled: bool
) -> None:
    auth = owner.auth
    storage_config(auth)
    listing = await publish(owner)
    first = await upload(owner)
    second = await upload(owner)
    ambiguous = await propose(owner, listing["id"], [first, second], monkeypatch)
    assert ambiguous["actions"] == []
    assert ambiguous["action_notices"]
    [card] = (await propose(owner, listing["id"], [first], monkeypatch))["actions"]
    conversation = (await auth.client.get(URL, headers=owner.headers)).json()[
        "conversation_id"
    ]
    confirmed = await approval(owner, card["id"], first, conversation)
    assert confirmed.status_code == 200

    row = await auth.db.get(Listing, UUID(listing["id"]))
    assert row is not None
    if cancelled:
        row.status = ListingStatus.CANCELLED
    else:
        row.version += 1
    await auth.db.commit()

    def refuse_copy(_storage: Storage, _source: str, _target: str) -> None:
        pytest.fail("Do not copy variants for a stale listing")

    monkeypatch.setattr(Storage, "copy_photo_variant", refuse_copy)
    await work(owner, card["id"])
    refreshed = await auth.client.get(URL, headers=owner.headers)
    assert refreshed.json()["items"][0]["actions"][0]["state"] == "failed"


async def test_other_thread_cannot_supply_or_confirm_photo(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    auth = owner.auth
    listing = await publish(owner)
    storage_config(auth)
    photo = await upload(owner)
    default = (await auth.client.get(URL, headers=owner.headers)).json()
    first = default["conversation_id"]
    created = await auth.client.post(
        "/api/v1/me/assistant/conversations", headers=headers_for(owner.headers)
    )
    assert created.status_code == 201, created.text
    second = created.json()["id"]

    await photo_message(
        auth, headers_for(owner.headers), [photo], conversation_id=first
    )
    guess = await propose(owner, listing["id"], [], monkeypatch, conversation_id=second)
    assert guess["actions"] == []
    assert guess["action_notices"]
    [card] = (
        await propose(owner, listing["id"], [], monkeypatch, conversation_id=first)
    )["actions"]
    assert card["parameters"]["photo_id"] == photo
    wrong_thread = await approval(owner, card["id"], photo, second)
    assert wrong_thread.status_code == 404
    assert await auth.db.get(File, UUID(card["id"])) is None
    assert (await approval(owner, card["id"], photo, first)).status_code == 200

    # The file is still live in the second thread. Only the originally
    # selected first-thread reference expires before the asynchronous job.
    await photo_message(
        auth, headers_for(owner.headers), [photo], conversation_id=second
    )
    await auth.db.execute(
        update(AssistantTurn)
        .where(
            AssistantTurn.conversation_id == UUID(first),
            AssistantTurn.photo_ids.contains([UUID(photo)]),
        )
        .values(
            created_at=clock.now() - auth.app.state.settings.assistant_history_retention
        )
    )
    await auth.db.commit()

    def refuse_copy(_storage: Storage, _source: str, _target: str) -> None:
        pytest.fail(
            "A retained reference in a different thread must not revive this action"
        )

    monkeypatch.setattr(Storage, "copy_photo_variant", refuse_copy)
    monkeypatch.setattr(
        photo_assignment, "get_settings", lambda: auth.app.state.settings
    )
    await work(owner, card["id"])
    refreshed = await auth.client.get(URL, headers=owner.headers)
    assert refreshed.json()["items"][0]["actions"][0]["state"] == "failed"
    auth.db.expire_all()
    destination = await auth.db.get(File, UUID(card["id"]))
    assert destination is not None
    assert destination.listing_id is None


async def test_pending_account_deletion_rejects_dedicated_approval(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    auth = owner.auth
    storage_config(auth)
    listing = await publish(owner)
    photo = await upload(owner)
    [card] = (await propose(owner, listing["id"], [photo], monkeypatch))["actions"]
    conversation = (await auth.client.get(URL, headers=owner.headers)).json()[
        "conversation_id"
    ]
    await auth.db.execute(
        update(User)
        .where(User.id == UUID(owner.tokens["user"]["id"]))
        .values(deletion_due_at=clock.now() + timedelta(hours=1))
    )
    await auth.db.commit()

    response = await approval(owner, card["id"], photo, conversation)
    assert response.status_code == 403, response.text
    assert response.json()["code"] == "account_deletion_pending"
    assert await auth.db.get(File, UUID(card["id"])) is None
    assert (
        await auth.db.scalar(
            select(OutboxMessage.id).where(OutboxMessage.topic == ATTACH_JOB)
        )
        is None
    )


@pytest.mark.parametrize("status", [ListingStatus.DRAFT, ListingStatus.CANCELLED])
async def test_non_live_listing_rejects_attachment_before_staging(
    owner: Account, monkeypatch: pytest.MonkeyPatch, status: ListingStatus
) -> None:
    storage_config(owner.auth)
    listing = await publish(owner)
    photo = await upload(owner)
    [card] = (await propose(owner, listing["id"], [photo], monkeypatch))["actions"]
    auth = owner.auth
    conversation = (await auth.client.get(URL, headers=owner.headers)).json()[
        "conversation_id"
    ]
    row = await auth.db.get(Listing, UUID(listing["id"]))
    assert row is not None
    row.status = status
    await auth.db.commit()
    denied = await approval(owner, card["id"], photo, conversation)
    assert denied.status_code == 409, denied.text
    assert await auth.db.get(File, UUID(card["id"])) is None
    unavailable = await propose(owner, listing["id"], [photo], monkeypatch)
    assert unavailable["actions"] == []


async def test_photo_and_text_approvals_cannot_replay_each_others_cards(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    storage_config(owner.auth)
    listing = await publish(owner)
    photo = await upload(owner)
    [attachment] = (await propose(owner, listing["id"], [photo], monkeypatch))[
        "actions"
    ]
    conversation = (await owner.auth.client.get(URL, headers=owner.headers)).json()[
        "conversation_id"
    ]
    script(
        monkeypatch,
        (EDIT_LISTING, {"listing_id": listing["id"], "title": "New exact title"}),
    )
    [text] = (await dialogue(owner, "Change the title"))["actions"]
    wrong_text = await resolve(owner, attachment, "confirm-listing-edit")
    assert wrong_text.status_code == 404, wrong_text.text
    wrong_photo = await approval(owner, text["id"], photo, conversation)
    assert wrong_photo.status_code == 404, wrong_photo.text
    malformed = await owner.auth.client.post(
        f"/api/v1/me/assistant/actions/{attachment['id']}/confirm-photo",
        headers=headers_for(owner.headers),
        json={
            "photo_id": photo,
            "conversation_id": conversation,
            "listing_id": listing["id"],
        },
    )
    assert malformed.status_code == 422, malformed.text
    assert (
        await owner.auth.db.scalar(
            select(OutboxMessage.id).where(OutboxMessage.topic == ATTACH_JOB)
        )
        is None
    )

    confirmed = await approval(owner, attachment["id"], photo, conversation)
    assert confirmed.status_code == 200, confirmed.text
    assert confirmed.json()["state"] == "confirmed"
    refused = await resolve(owner, attachment, "confirm-listing-edit")
    assert refused.status_code == 404, refused.text
    mismatch = await approval(owner, attachment["id"], str(uuid4()), conversation)
    assert mismatch.status_code == 404, mismatch.text
    executed = await resolve(owner, text, "confirm-listing-edit")
    assert executed.status_code == 200, executed.text
    refused_replay = await approval(owner, text["id"], photo, conversation)
    assert refused_replay.status_code == 404, refused_replay.text
