"""Synthetic assistant/normal listing entrypoint tests; no remote provider."""

import asyncio
from typing import Any
from uuid import UUID

import pytest
from sqlalchemy import select

from campus.modules.ai.actions import AssistantActionParameters, action_catalog
from campus.modules.ai.listing_edit import EDIT_LISTING
from campus.modules.identity import Role, RoleAssignment
from campus.modules.listings import ListingEvent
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
from tests.test_identity import auth as auth  # noqa: PLC0414
from tests.test_listings import borrower as borrower  # noqa: PLC0414
from tests.test_listings import owner as owner  # noqa: PLC0414
from tests.test_listings import publish, request
from tests.test_profile import Account
from tests.test_profile import places as places  # noqa: PLC0414

CONFIRM = "confirm-listing-edit"


def test_only_narrow_edit_proposal_is_model_visible(client: Any) -> None:
    tools = action_catalog(client.app.openapi())
    assert "edit_listing" not in tools
    schema = tools[EDIT_LISTING].schema
    assert set(schema["properties"]) == {"listing_id", "title", "description"}
    assert schema["required"] == ["listing_id"]
    assert schema["additionalProperties"] is False
    assert "listing_edit" not in AssistantActionParameters(units=2).model_dump()


async def test_preview_is_immutable_and_double_confirmation_is_idempotent(
    owner: Account, borrower: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    await allow_actions(owner)
    original = await publish(owner, title="Lamp", description="On campus")
    path = f"/{original['id']}"
    proposed = "On campus after 18:00"
    script(
        monkeypatch,
        (EDIT_LISTING, {"listing_id": original["id"], "description": proposed}),
    )
    [card] = (await dialogue(owner, "Pickup after 18:00"))["actions"]
    preview = {
        "before": {"title": "Lamp", "description": "On campus"},
        "after": {"title": "Lamp", "description": proposed},
    }
    assert card["parameters"]["listing_edit"] == preview
    assert (await request(owner, "GET", path)).json() == original

    script(monkeypatch)
    await dialogue(owner, "Да, подтверждаю")
    assert (await resolve(owner, card)).status_code == 404
    assert (await resolve(owner, card, "send-draft")).status_code == 404
    assert (await resolve(borrower, card, CONFIRM)).status_code == 404
    assert (await request(owner, "GET", path)).json() == original

    # Even a client-supplied replacement payload cannot change stored fields.
    endpoint = f"/api/v1/me/assistant/actions/{card['id']}/{CONFIRM}"
    response, replay = await asyncio.gather(
        owner.auth.client.post(
            endpoint,
            json={"title": "Unseen title", "description": "Unseen description"},
            headers=headers_for(owner.headers),
        ),
        resolve(owner, card, CONFIRM),
    )
    for result in (response, replay):
        assert result.status_code == 200, result.text
        assert result.json()["state"] == "executed"
        assert result.json()["parameters"]["listing_edit"] == preview

    updated = (await request(owner, "GET", path)).json()
    assert updated == {
        **original,
        "version": original["version"] + 1,
        "description": proposed,
    }
    history = (
        await owner.auth.db.scalars(
            select(ListingEvent).where(
                ListingEvent.listing_id == UUID(original["id"]),
                ListingEvent.action == "edited",
            )
        )
    ).all()
    assert len(history) == 1
    assert history[0].via_assistant


@pytest.mark.parametrize(
    "changes",
    [
        {"price": 5},
        {"visibility": "dormitory"},
        {"status": "hidden"},
        {"photo_ids": []},
        {"version": 1},
        {"title": ""},
        {"title": "x" * 101},
        {"description": None},
        {},
    ],
)
async def test_reject_unapproved_fields_and_invalid_or_empty_changes(
    owner: Account, monkeypatch: pytest.MonkeyPatch, changes: dict[str, Any]
) -> None:
    await allow_actions(owner)
    listing = await publish(owner)
    script(monkeypatch, (EDIT_LISTING, {"listing_id": listing["id"], **changes}))
    result = await dialogue(owner)
    assert result["actions"] == []
    assert len(result["action_notices"]) == 1
    assert (await request(owner, "GET", f"/{listing['id']}")).json() == listing


async def test_not_even_an_admin_can_edit_another_users_listing_from_assistant(
    owner: Account, borrower: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    await allow_actions(borrower)
    listing = await publish(owner)
    owner.auth.db.add(
        RoleAssignment(
            user_id=UUID(borrower.tokens["user"]["id"]), role=Role.ADMINISTRATOR
        )
    )
    await owner.auth.db.commit()
    script(
        monkeypatch, (EDIT_LISTING, {"listing_id": listing["id"], "title": "Changed"})
    )
    result = await dialogue(borrower)
    assert result["actions"] == []
    assert len(result["action_notices"]) == 1
    assert (await request(owner, "GET", f"/{listing['id']}")).json() == listing


async def test_changed_listing_requires_current_preview(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    await allow_actions(owner)
    listing = await publish(owner)
    path = f"/{listing['id']}"
    script(
        monkeypatch, (EDIT_LISTING, {"listing_id": listing["id"], "title": "Proposed"})
    )
    [card] = (await dialogue(owner))["actions"]
    manual = await request(
        owner,
        "PATCH",
        path,
        {
            "version": listing["version"],
            "title": "Manual",
            "description": "Updated manually",
        },
    )
    assert manual.status_code == 200, manual.text
    history = await owner.auth.client.get(URL, headers=owner.headers)
    assert history.json()["items"][0]["actions"][0]["state"] == "expired"
    stale = await resolve(owner, card, CONFIRM)
    assert stale.status_code == 409, stale.text
    assert stale.json()["code"] == "assistant-listing-edit-changed"
    assert "new preview" in stale.json()["detail"]
    assert (await request(owner, "GET", path)).json() == manual.json()

    [fresh] = (await dialogue(owner, "Create a new edit preview"))["actions"]
    assert fresh["parameters"]["listing_edit"]["before"]["title"] == "Manual"
    assert (await resolve(owner, fresh, "reject")).json()["state"] == "rejected"
    assert (await resolve(owner, fresh, CONFIRM)).status_code == 409


async def test_cancelled_listing_cannot_be_edited(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    await allow_actions(owner)
    listing = await publish(owner)
    path = f"/{listing['id']}"
    script(
        monkeypatch, (EDIT_LISTING, {"listing_id": listing["id"], "title": "Proposed"})
    )
    [card] = (await dialogue(owner))["actions"]
    canceled = await request(owner, "POST", f"{path}/cancel")
    assert canceled.status_code == 200, canceled.text
    assert (await resolve(owner, card, CONFIRM)).status_code == 409
    assert (await dialogue(owner))["actions"] == []
    current = (await request(owner, "GET", path)).json()
    assert current["status"] == "cancelled"
    assert current["title"] == listing["title"]


async def test_edit_confirmation_requires_its_active_conversation(
    owner: Account, borrower: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    await allow_actions(owner)
    original = await publish(owner, title="Lamp")
    active = await create(owner.auth, headers_for(owner.headers))
    other = await create(owner.auth, headers_for(owner.headers))
    foreign = await create(borrower.auth, headers_for(borrower.headers))
    script(
        monkeypatch,
        (EDIT_LISTING, {"listing_id": original["id"], "title": "Desk lamp"}),
    )
    [card] = (
        await turn(
            owner.auth, headers_for(owner.headers), "Rename to Desk lamp", active
        )
    )["actions"]
    path = f"/api/v1/me/assistant/actions/{card['id']}"
    for account, scope, outcome in [
        (owner, None, CONFIRM),
        (owner, other, CONFIRM),
        (owner, foreign, CONFIRM),
        (borrower, active, CONFIRM),
        (owner, active, "confirm"),
    ]:
        response = await account.auth.client.post(
            f"{path}/{outcome}",
            headers=headers_for(account.headers),
            params={"conversation_id": scope} if scope is not None else {},
        )
        assert response.status_code == 404, response.text

    listing_path = f"/{original['id']}"
    assert (await request(owner, "GET", listing_path)).json() == original
    response = await owner.auth.client.post(
        f"{path}/{CONFIRM}",
        headers=headers_for(owner.headers),
        params={"conversation_id": active},
    )
    assert response.status_code == 200, response.text
    assert response.json()["state"] == "executed"
    assert (await request(owner, "GET", listing_path)).json() == {
        **original,
        "title": "Desk lamp",
        "version": original["version"] + 1,
    }
