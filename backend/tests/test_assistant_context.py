"""Draft attachments are read anew, minimized, and bound to the replay key."""

import json
from collections.abc import AsyncIterator
from datetime import datetime
from typing import Any
from uuid import UUID

import pytest
from pydantic_ai.messages import ModelMessage, ModelRequest, UserPromptPart
from pydantic_ai.models.function import AgentInfo, FunctionModel
from sqlalchemy import select, update

from campus.modules.ai import gateway
from campus.modules.ai.models import AssistantTurn
from campus.modules.identity import Role
from campus.modules.listings import Listing, ListingStatus
from tests.test_assistant import URL, allow_actions, headers_for
from tests.test_community_pages import club
from tests.test_listings import publish
from tests.test_profile import Account
from tests.test_resource_booking import (
    auth,
    book,
    borrower,
    owner,
    places,
    resource,
    set_role,
    start,
)

__all__ = ["auth", "borrower", "owner", "places", "resource", "start"]

CONTEXT = "/api/v1/me/assistant/context"


async def preview(
    account: Account, kind: str, target: str, conversation: str | None = None
) -> Any:
    return await account.auth.client.get(
        f"{CONTEXT}/{kind}/{target}",
        headers=account.headers,
        params={"conversation_id": conversation} if conversation is not None else {},
    )


async def test_listing_context_is_minimal_fresh_and_bound_to_replay(  # noqa: PLR0915 - default, selected thread and stale permissions in one round trip
    borrower: Account, owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    await allow_actions(borrower)
    listing = await publish(
        owner, title="A desk", description="Not shared with the assistant context"
    )
    other = await publish(owner, title="Another desk")
    response = await preview(borrower, "listing", listing["id"])
    assert response.status_code == 200, response.text
    assert response.headers["Cache-Control"] == "private, no-store"
    assert response.json()["title"] == "A desk"
    assert "description" not in response.json()
    capture: list[dict[str, Any]] = []

    async def stream(messages: list[ModelMessage], _: AgentInfo) -> AsyncIterator[str]:
        request = messages[-1]
        assert isinstance(request, ModelRequest)
        prompt = request.parts[-1]
        assert isinstance(prompt, UserPromptPart)
        assert isinstance(prompt.content, str)
        capture.append(json.loads(prompt.content))
        yield "It is a giveaway listing."

    monkeypatch.setattr(
        gateway, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    signed = headers_for(borrower.headers)
    token = {"kind": "listing", "id": listing["id"]}
    body = {"text": "What is this?", "context": token}
    assert not capture
    sent = await borrower.auth.client.post(URL, headers=signed, json=body)
    assert sent.status_code == 200, sent.text
    assert "event: done" in sent.text
    assert '"has_context":true' in sent.text
    assert capture == [
        {
            "campus_user_request": "What is this?",
            "campus_context": {
                "target": token,
                "title": "A desk",
                "status": "active",
                "listing_kind": "giveaway",
            },
        }
    ]
    replay = await borrower.auth.client.post(URL, headers=signed, json=body)
    assert replay.status_code == 200, replay.text
    assert len(capture) == 1
    mismatch = await borrower.auth.client.post(
        URL,
        headers=signed,
        json={**body, "context": {"kind": "listing", "id": other["id"]}},
    )
    assert mismatch.status_code == 422, mismatch.text
    assert mismatch.json()["code"] == "idempotency_key_reused"
    row = await borrower.auth.db.scalar(select(AssistantTurn))
    assert row is not None
    assert row.context_ref == token
    assert row.prompt == "What is this?"

    # The same mutation key is independently scoped to each owned conversation.
    named = await borrower.auth.client.post(
        "/api/v1/me/assistant/conversations", headers=headers_for(borrower.headers)
    )
    assert named.status_code == 201, named.text
    params = {"conversation_id": named.json()["id"]}
    named_send = await borrower.auth.client.post(
        URL, headers=signed, params=params, json=body
    )
    assert named_send.status_code == 200, named_send.text
    assert "event: done" in named_send.text
    assert len(capture) == 2
    named_replay = await borrower.auth.client.post(
        URL, headers=signed, params=params, json=body
    )
    assert named_replay.status_code == 200
    assert len(capture) == 2

    # The listing was visible at attachment time, but must not be re-used now.
    await borrower.auth.db.execute(
        update(Listing)
        .where(Listing.id == UUID(listing["id"]))
        .values(status=ListingStatus.HIDDEN)
    )
    await borrower.auth.db.commit()
    assert (await preview(borrower, "listing", listing["id"])).status_code == 404
    for headers in (signed, headers_for(borrower.headers)):
        failure = await borrower.auth.client.post(URL, headers=headers, json=body)
        assert failure.status_code == 404, failure.text
    assert len(capture) == 2


async def test_only_booking_owner_and_public_club_metadata_can_be_attached(
    owner: Account, borrower: Account, resource: str, start: datetime
) -> None:
    # The resource fixture elevates owner to administrator; no role can use
    # another member's booking as assistant context.
    booking = await book(borrower, resource, start)
    assert booking.status_code == 201, booking.text
    booking_id = booking.json()["id"]
    response = await preview(borrower, "booking", booking_id)
    assert response.status_code == 200, response.text
    assert response.json()["title"]
    assert response.json()["timezone"] == "Europe/Moscow"
    assert "user_id" not in response.json()
    assert (await preview(owner, "booking", booking_id)).status_code == 404
    await allow_actions(owner)
    rejected = await owner.auth.client.post(
        URL,
        headers=headers_for(owner.headers),
        json={"text": "When is it?", "context": {"kind": "booking", "id": booking_id}},
    )
    assert rejected.status_code == 404, rejected.text

    club_id = (await club(borrower)).rsplit("/", 1)[-1]
    public = await preview(owner, "club", club_id)
    assert public.status_code == 200, public.text
    assert public.json()["title"] == "Robotics"
    assert "owner_id" not in public.json()
    assert "description" not in public.json()
    assert (await preview(owner, "club", booking_id)).status_code == 404


async def test_admin_cannot_use_listing_not_visible_to_a_member(
    owner: Account, borrower: Account
) -> None:
    from tests.affiliation_helpers import confirm_areas  # noqa: PLC0415 - fixture is case-local

    await confirm_areas(owner)
    private = await publish(owner, visibility="dormitory", title="Hidden to borrower")
    await set_role(borrower, Role.ADMINISTRATOR)
    assert (await preview(borrower, "listing", private["id"])).status_code == 404
    assert (await preview(owner, "listing", private["id"])).status_code == 200


async def test_scoped_preview_and_official_submission_require_current_access(
    borrower: Account, owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    await allow_actions(borrower)
    listing = await publish(owner, title="Visible attachment")
    url = "/api/v1/me/assistant/conversations"
    named = await borrower.auth.client.post(url, headers=headers_for(borrower.headers))
    foreign = await owner.auth.client.post(url, headers=headers_for(owner.headers))
    assert named.status_code == foreign.status_code == 201
    active = named.json()["id"]
    allowed = await preview(borrower, "listing", listing["id"], active)
    assert allowed.status_code == 200
    assert allowed.headers["Cache-Control"] == "private, no-store"
    assert (
        await preview(borrower, "listing", listing["id"], foreign.json()["id"])
    ).status_code == 404

    capture = []

    async def stream(messages: list[ModelMessage], _: AgentInfo) -> AsyncIterator[str]:
        request = messages[-1]
        assert isinstance(request, ModelRequest)
        prompt = request.parts[-1]
        assert isinstance(prompt, UserPromptPart)
        assert isinstance(prompt.content, str)
        capture.append(json.loads(prompt.content))
        yield "UNSUPPORTED filler statement."

    monkeypatch.setattr(
        gateway, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    payload = {
        "text": "Campus reference: library opening times",
        "context": {"kind": "listing", "id": listing["id"]},
    }
    key = headers_for(borrower.headers)
    params = {"conversation_id": active}
    posted = await borrower.auth.client.post(
        URL, headers=key, params=params, json=payload
    )
    assert posted.status_code == 200, posted.text
    assert "event: done" in posted.text
    assert "UNSUPPORTED filler" not in posted.text
    assert capture == [{"campus_user_request": payload["text"]}]

    await borrower.auth.db.execute(
        update(Listing)
        .where(Listing.id == UUID(listing["id"]))
        .values(status=ListingStatus.HIDDEN)
    )
    await borrower.auth.db.commit()
    for headers in (key, headers_for(borrower.headers)):
        stale = await borrower.auth.client.post(
            URL, headers=headers, params=params, json=payload
        )
        assert stale.status_code == 404, stale.text
    assert len(capture) == 1
