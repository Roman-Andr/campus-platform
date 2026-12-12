"""Publishing through an assistant card and the real listing domain."""

import asyncio
import json
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any
from uuid import UUID, uuid4

import pytest
import time_machine
from sqlalchemy import func, select

from campus.modules.ai.actions import action_catalog
from campus.modules.ai.publishing import PUBLISH_GIVEAWAY, PUBLISH_HELP
from campus.modules.identity import Role, RoleAssignment, User
from campus.modules.listings import FOOD_CATEGORY_ID, Listing, ListingEvent
from tests.test_assistant import allow_actions, configure, dialogue, resolve, script
from tests.test_identity import auth as auth  # noqa: PLC0414
from tests.test_listings import borrower as borrower  # noqa: PLC0414
from tests.test_listings import owner as owner  # noqa: PLC0414
from tests.test_listings import request
from tests.test_profile import Account, Places
from tests.test_profile import places as places  # noqa: PLC0414


async def allow_publication_actions(account: Account) -> None:
    await allow_actions(account)
    # These tests have an in-process FakeModel and check publication, not the
    # provider timeout. Make them insensitive to a busy shared test worker.
    configure(account.auth, ai_daily_tokens=500_000, ai_timeout=45.0)


async def arguments(account: Account, **fields: Any) -> dict[str, Any]:
    response = await request(account, "GET", "/categories")
    category = next(
        row for row in response.json()["items"] if row["id"] != str(FOOD_CATEGORY_ID)
    )
    return {
        "title": "A table lamp",
        "description": "Pickup on campus",
        "category_id": category["id"],
        **fields,
    }


@pytest.mark.parametrize("operation", [PUBLISH_GIVEAWAY, PUBLISH_HELP])
async def test_preview_and_once_only_confirmation(
    owner: Account,
    borrower: Account,
    monkeypatch: pytest.MonkeyPatch,
    operation: str,
) -> None:
    await allow_publication_actions(owner)
    body = await arguments(owner)
    if operation == PUBLISH_HELP:
        body.update(
            until={"day": "tomorrow", "local_time": "19:00"},
            help_location="  Campus entrance  ",
            points_duration_minutes=60,
        )
    with time_machine.travel(datetime(2026, 12, 12, 16, tzinfo=UTC), tick=False):
        script(monkeypatch, ("categories", {}), (operation, body))
        exchange = await dialogue(owner, "Publish my listing")
        (card,) = exchange["actions"]
        assert card["state"] == "proposed"
        assert card["target_id"] == card["id"]
        assert body["description"] in card["parameters"]["text"]
        preview = card["listing_preview"]
        assert preview["title"] == body["title"]
        assert preview["description"] == body["description"]
        assert preview["visibility"] == "city"
        assert preview["audience"] == "students"
        assert preview["category_id"] == body["category_id"]
        assert preview["category_name"]
        assert preview["area_name"]
        if operation == PUBLISH_HELP:
            assert preview["deadline"] == "2026-12-13T16:00:00Z"
            assert preview["help_location"] == "Campus entrance"
            assert preview["points_duration_minutes"] == 60
        assert (await resolve(borrower, card)).status_code == 404
        await dialogue(owner, "да")
        assert (
            await owner.auth.db.scalar(select(func.count()).select_from(Listing)) == 0
        )
        assert (
            await owner.auth.db.scalar(select(func.count()).select_from(ListingEvent))
            == 0
        )

        responses = await asyncio.gather(*(resolve(owner, card) for _ in range(3)))
    assert all(response.status_code == 200 for response in responses)
    listing_ids = {response.json()["target_id"] for response in responses}
    (published_id,) = listing_ids
    assert published_id != card["id"]
    assert all(response.json()["state"] == "executed" for response in responses)
    listing = await owner.auth.db.scalar(select(Listing))
    assert listing is not None
    assert str(listing.id) == published_id
    assert listing.author_id == UUID(owner.tokens["user"]["id"])
    assert listing.title == preview["title"]
    assert listing.description == preview["description"]
    event = await owner.auth.db.scalar(select(ListingEvent))
    assert event is not None
    assert event.via_assistant


async def test_reject_and_invalid_area_never_publish(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    await allow_publication_actions(owner)
    owner.auth.db.add(
        RoleAssignment(
            user_id=UUID(owner.tokens["user"]["id"]), role=Role.ADMINISTRATOR
        )
    )
    await owner.auth.db.commit()
    body = await arguments(owner)
    for invalid in (
        {"visibility": "university"},
        {"visibility": "dormitory"},
        {"draft": True},
        {"category_id": str(uuid4())},
    ):
        script(monkeypatch, (PUBLISH_GIVEAWAY, {**body, **invalid}))
        exchange = await dialogue(owner, "Publish this listing")
        assert not exchange["actions"]
        assert exchange["action_notices"]

    script(monkeypatch, (PUBLISH_GIVEAWAY, body))
    (card,) = (await dialogue(owner, "Publish this listing"))["actions"]
    assert (await resolve(owner, card, "reject")).json()["state"] == "rejected"
    assert (await resolve(owner, card)).status_code == 409
    assert await owner.auth.db.scalar(select(func.count()).select_from(Listing)) == 0


async def test_area_changes_after_preview_prevent_publication(
    owner: Account, monkeypatch: pytest.MonkeyPatch, places: Places
) -> None:
    await allow_publication_actions(owner)
    script(monkeypatch, (PUBLISH_GIVEAWAY, await arguments(owner)))
    (card,) = (await dialogue(owner, "Publish this listing"))["actions"]
    user = await owner.auth.db.get(User, UUID(owner.tokens["user"]["id"]))
    assert user is not None
    user.city_id = places.perm
    user.faculty_id = places.perm_faculty
    user.dormitory_id = places.perm_dormitory
    await owner.auth.db.commit()
    result = await resolve(owner, card)
    assert result.status_code == 409, result.text
    assert result.json()["code"] == "assistant-action-changed"
    assert await owner.auth.db.scalar(select(func.count()).select_from(Listing)) == 0


async def test_food_deadline_is_pinned_at_preview(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    await allow_publication_actions(owner)
    body = await arguments(owner, category_id=str(FOOD_CATEGORY_ID))
    now = datetime(2026, 12, 12, 16, tzinfo=UTC)
    script(monkeypatch, (PUBLISH_GIVEAWAY, body))
    with time_machine.travel(now, tick=False):
        (card,) = (await dialogue(owner, "Publish this giveaway"))["actions"]
        expected = card["listing_preview"]["deadline"]
        assert expected is not None
    with time_machine.travel(now + timedelta(minutes=1), tick=False):
        response = await resolve(owner, card)
    assert response.status_code == 200, response.text
    listing = await owner.auth.db.scalar(select(Listing))
    assert listing is not None
    assert listing.expires_at is not None
    assert listing.expires_at == datetime.fromisoformat(expected)


@pytest.mark.parametrize("canonical", [False, True], ids=["runtime", "canonical"])
def test_publication_catalog_exposes_only_expected_arguments(
    client: Any, *, canonical: bool
) -> None:
    if canonical:
        schema_path = Path(__file__).parents[2] / "app/openapi/openapi.json"
        document = json.loads(schema_path.read_text())
    else:
        document = client.app.openapi()
    catalog = action_catalog(document)
    for name in (PUBLISH_GIVEAWAY, PUBLISH_HELP):
        schema = catalog[name].schema
        assert set(schema["required"]) == {"title", "description", "category_id"}
        assert schema["additionalProperties"] is False
        assert schema["properties"]["category_id"] == {
            "type": "string",
            "format": "uuid",
        }
        assert (
            not {"draft", "author_id", "trust_min_completed"}
            & schema["properties"].keys()
        )


def test_publication_catalog_rejects_invalid_category_schema(client: Any) -> None:
    document = client.app.openapi().copy()
    schemas = document["components"]["schemas"]
    giveaway = schemas["GiveawayInput"]
    document["components"] = {
        **document["components"],
        "schemas": {
            **schemas,
            "GiveawayInput": {
                **giveaway,
                "properties": {
                    **giveaway["properties"],
                    "category_id": {
                        "type": ["string", "integer", "null"],
                        "format": "uuid",
                    },
                },
            },
        },
    }
    with pytest.raises(
        RuntimeError, match="Invalid assistant publication category schema"
    ):
        action_catalog(document)
