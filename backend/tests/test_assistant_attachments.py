"""Scoped retained photo library and explicit draft-reuse acceptance."""

from datetime import timedelta
from typing import Any
from urllib.parse import parse_qs, urlsplit
from uuid import UUID

import pytest
from httpx2 import Response
from sqlalchemy import select

from campus.core import clock
from campus.modules.ai import gateway
from campus.modules.ai.models import AssistantTurn
from campus.modules.files import File
from tests.test_ai_gateway import login
from tests.test_assistant import URL, headers_for
from tests.test_assistant_conversations import create
from tests.test_assistant_photos import PHOTOS, photo_message, storage_config, upload
from tests.test_identity import Auth
from tests.test_listings import auth, owner, places
from tests.test_profile import Account

__all__ = ["auth", "owner", "places"]


async def _library(
    auth: Auth,
    headers: dict[str, str],
    **params: str | int,
) -> dict[str, Any]:
    response = await auth.client.get(PHOTOS, headers=headers, params=params)
    assert response.status_code == 200, response.text
    assert response.headers["cache-control"] == "private, no-store"
    page: dict[str, Any] = response.json()
    return page


async def _reused(
    auth: Auth,
    headers: dict[str, str],
    ids: list[str],
    *,
    conversation: str | None = None,
    uploaded: list[str] | None = None,
) -> Response:
    return await auth.client.post(
        URL,
        headers=headers,
        params={"conversation_id": conversation} if conversation else None,
        json={"text": "", "photo_ids": uploaded or [], "reused_photo_ids": ids},
    )


async def test_attachment_library_deduplicates_and_pages_by_private_dialogue(
    owner: Account,
) -> None:
    auth = owner.auth
    headers = owner.headers
    storage_config(auth)
    _, outsider = await login(auth, email="other-library@university.example")
    other = await create(auth, headers_for(headers))
    assert (await _library(auth, headers))["items"] == []
    first = await upload(owner)
    second = await upload(owner)
    await upload(owner)  # An unbound form never enters the library.
    await photo_message(auth, headers_for(headers), [first, second])
    await photo_message(auth, headers_for(headers), [first])
    first_page = await _library(auth, headers, size=1)
    assert [item["id"] for item in first_page["items"]] == [second]
    cursor = first_page["next_page"]
    assert cursor
    last_page = await _library(auth, headers, cursor=cursor)
    assert [item["id"] for item in last_page["items"]] == [first]
    assert last_page["next_page"] is None
    assert (await _library(auth, headers, conversation_id=other))["items"] == []
    assert (await _library(auth, outsider))["items"] == []
    assert (
        await auth.client.get(
            PHOTOS, headers=headers, params={"conversation_id": other, "cursor": cursor}
        )
    ).status_code == 400
    assert (
        await auth.client.get(
            PHOTOS, headers=outsider, params={"conversation_id": other}
        )
    ).status_code == 404

    latest = await auth.client.get(URL, headers=headers)
    conversation_id = latest.json()["conversation_id"]
    preview = f"{PHOTOS}/{first}"
    assert (
        await auth.client.get(
            preview, headers=headers, params={"conversation_id": other}
        )
    ).status_code == 404
    authorized = await auth.client.get(
        preview, headers=headers, params={"conversation_id": conversation_id}
    )
    assert authorized.status_code == 200
    assert authorized.headers["cache-control"] == "private, no-store"
    assert "/preview?" in authorized.json()["preview_url"]
    file = await auth.db.get(File, UUID(first), populate_existing=True)
    assert file is not None
    file.expires_at = clock.now() + timedelta(seconds=20)
    await auth.db.commit()
    limited = await auth.client.get(
        preview, headers=headers, params={"conversation_id": conversation_id}
    )
    assert limited.status_code == 200
    expiry = parse_qs(urlsplit(limited.json()["preview_url"]).query)["X-Amz-Expires"]
    assert 0 < int(expiry[0]) <= 20
    assert (
        await auth.client.get(
            preview, headers=outsider, params={"conversation_id": conversation_id}
        )
    ).status_code == 404


async def test_reuse_binds_order_and_scope_without_model_or_new_upload(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    auth = owner.auth
    headers = owner.headers
    storage_config(auth)
    first, second = await upload(owner), await upload(owner)
    await photo_message(auth, headers_for(headers), [first, second])
    other = await create(auth, headers_for(headers))

    def no_model(_: str) -> None:
        pytest.fail("Photo-only reuse must not contact a model")

    monkeypatch.setattr(gateway, "infer_model", no_model)
    key = headers_for(headers)
    used = await _reused(auth, key, [first, second])
    assert used.status_code == 200, used.text
    assert "event: done" in used.text
    assert (await _reused(auth, key, [first, second])).text == used.text
    reordered = await _reused(auth, key, [second, first])
    changed_part = await _reused(auth, key, [second], uploaded=[first])
    assert reordered.status_code == 422
    assert changed_part.status_code == 422
    assert (
        await _reused(auth, headers_for(headers), [first], conversation=other)
    ).status_code == 404
    assert (
        await _reused(auth, headers_for(headers), [first], uploaded=[first])
    ).status_code == 422
    assert (
        await _reused(auth, headers_for(headers), [await upload(owner)])
    ).status_code == 404
    assert {item["id"] for item in (await _library(auth, headers))["items"]} == {
        first,
        second,
    }


async def test_scoped_replay_denies_retired_file_without_affecting_legacy_replay(
    owner: Account,
) -> None:
    auth = owner.auth
    headers = owner.headers
    storage_config(auth)
    photo = await upload(owner)
    legacy_key, scoped_key = headers_for(headers), headers_for(headers)
    legacy = await photo_message(auth, legacy_key, [photo])
    assert (await _reused(auth, scoped_key, [photo])).status_code == 200
    async with auth.app.state.session_factory.begin() as session:
        file = await session.get(File, UUID(photo))
        assert file is not None
        file.expires_at = clock.now() - timedelta(seconds=1)
    assert (await _reused(auth, scoped_key, [photo])).status_code == 404
    assert await photo_message(auth, legacy_key, [photo]) == legacy


async def test_pending_expired_and_cleared_assets_never_become_reusable(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    auth = owner.auth
    headers = owner.headers
    storage_config(auth)
    history = await auth.client.get(URL, headers=headers)
    conversation = UUID(history.json()["conversation_id"])
    pending, expired, kept = (
        await upload(owner),
        await upload(owner),
        await upload(owner),
    )
    pending_file = await auth.db.get(File, UUID(pending))
    assert pending_file is not None
    auth.db.add(
        AssistantTurn(
            user_id=pending_file.owner_id,
            conversation_id=conversation,
            prompt="Pending",
            photo_ids=[UUID(pending)],
        )
    )
    await auth.db.commit()
    # Directly seed retained fixtures without disturbing the pending claim.
    now = clock.now()
    async with auth.app.state.session_factory.begin() as session:
        for photo_id in (expired, kept):
            file = await session.get(File, UUID(photo_id))
            assert file is not None
            if photo_id == expired:
                file.expires_at = now - timedelta(seconds=1)
            session.add(
                AssistantTurn(
                    user_id=file.owner_id,
                    conversation_id=conversation,
                    prompt="",
                    answer="",
                    tokens=0,
                    photo_ids=[UUID(photo_id)],
                )
            )
    assert [item["id"] for item in (await _library(auth, headers))["items"]] == [kept]
    for photo_id in (pending, expired):
        assert (
            await auth.client.get(
                f"{PHOTOS}/{photo_id}",
                headers=headers,
                params={"conversation_id": str(conversation)},
            )
        ).status_code == 404
    # Clear removes the pending reference and revokes the last retained asset.
    monkeypatch.setattr(gateway, "infer_model", lambda _: pytest.fail("not needed"))
    assert (
        await auth.client.delete(URL, headers=headers_for(headers))
    ).status_code == 204
    assert (await _library(auth, headers))["items"] == []
    assert (await _reused(auth, headers_for(headers), [kept])).status_code == 404


async def test_scoped_signing_ends_with_last_claim_in_that_conversation(
    owner: Account,
) -> None:
    auth = owner.auth
    headers = owner.headers
    storage_config(auth)
    photo = await upload(owner)
    await photo_message(auth, headers_for(headers), [photo])
    default = UUID(
        (await auth.client.get(URL, headers=headers)).json()["conversation_id"]
    )
    other = await create(auth, headers_for(headers))
    shared = await auth.client.post(
        URL,
        headers=headers_for(headers),
        params={"conversation_id": other},
        json={"text": "", "photo_ids": [photo]},
    )
    assert shared.status_code == 200
    assert "event: done" in shared.text
    original = await auth.db.scalar(
        select(AssistantTurn).where(AssistantTurn.conversation_id == default)
    )
    assert original is not None
    original.created_at = (
        clock.now() - auth.settings.assistant_history_retention + timedelta(seconds=20)
    )
    await auth.db.commit()
    url = f"{PHOTOS}/{photo}"
    for scope, scoped_soon in ((str(default), True), (other, False), (None, False)):
        result = await auth.client.get(
            url,
            headers=headers,
            params={"conversation_id": scope} if scope else None,
        )
        assert result.status_code == 200, result.text
        ttl = int(parse_qs(urlsplit(result.json()["url"]).query)["X-Amz-Expires"][0])
        assert ttl > 0
        assert (ttl <= 20) is scoped_soon

    original = await auth.db.get(AssistantTurn, original.id, populate_existing=True)
    assert original is not None
    original.created_at = (
        clock.now()
        - auth.settings.assistant_history_retention
        + timedelta(milliseconds=500)
    )
    await auth.db.commit()
    assert (
        await auth.client.get(
            url, headers=headers, params={"conversation_id": str(default)}
        )
    ).status_code == 404
    assert (
        await auth.client.get(url, headers=headers, params={"conversation_id": other})
    ).status_code == 200
