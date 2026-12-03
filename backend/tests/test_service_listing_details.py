"""Skill and help listing fields via HTTP and PostgreSQL."""

from typing import Any

import pytest

from tests.test_listing_search import search
from tests.test_listings import auth, borrower, owner, places, request
from tests.test_listings_help import help_request, publish_help
from tests.test_listings_skills import category_id, publish_skill, skill_body
from tests.test_profile import Account

__all__ = ["auth", "borrower", "owner", "places"]


def edit_body(listing: dict[str, Any], **changes: Any) -> dict[str, Any]:
    return {
        "title": listing["title"],
        "description": listing["description"],
        "version": listing["version"],
        **changes,
    }


async def test_skill_tags_match_catalog_and_track_edits(
    owner: Account, borrower: Account
) -> None:
    listing = await publish_skill(
        owner, tags=[" Chess ", "CHESS", "Шахматы"], preferred_format="online"
    )
    assert listing["tags"] == ["chess", "шахматы"]
    assert listing["preferred_format"] == "online"
    path = f"/{listing['id']}"
    detail = await request(borrower, "GET", path)
    assert detail.json()["tags"] == listing["tags"]
    assert detail.json()["preferred_format"] == "online"
    found = (await search(borrower, "tutoring chess"))["items"]
    assert [item["id"] for item in found] == [listing["id"]]
    assert (await search(borrower, "шахматами"))["items"][0]["id"] == listing["id"]

    changes = edit_body(listing, tags=["Puzzles"], preferred_format="in_person")
    rejected = await request(borrower, "PATCH", path, changes)
    assert rejected.status_code == 403
    edited = await request(owner, "PATCH", path, changes)
    assert edited.status_code == 200, edited.text
    assert edited.json()["tags"] == ["puzzles"]
    assert edited.json()["preferred_format"] == "in_person"
    assert (await search(borrower, "chess"))["items"] == []
    assert (await search(borrower, "puzzle"))["items"][0]["id"] == listing["id"]


@pytest.mark.parametrize("tags", [[" "], ["x" * 33], list("abcdef")])
async def test_skill_limits_return_problem_details(
    owner: Account, tags: list[str]
) -> None:
    response = await request(
        owner,
        "POST",
        "/skills",
        skill_body(category_id=await category_id(owner), tags=tags),
    )
    assert response.status_code == 422, response.text
    assert response.headers["content-type"] == "application/problem+json"
    assert response.json()["code"] == "listing_skill_tags_invalid"


async def test_omitted_skill_fields_remain_backward_compatible(owner: Account) -> None:
    listing = await publish_skill(owner)
    assert listing["tags"] == []
    assert listing["preferred_format"] == "any"
    path = f"/{listing['id']}"
    edited = await request(owner, "PATCH", path, edit_body(listing))
    assert edited.status_code == 200, edited.text
    assert edited.json()["tags"] == []
    assert edited.json()["preferred_format"] == "any"


async def test_help_location_is_optional_and_editable(
    owner: Account, borrower: Account
) -> None:
    listing = await help_request(owner, category_id=None)
    assert listing["help_location"] is None
    path = f"/{listing['id']}"
    changes = edit_body(listing, help_location="  Main library  ")
    rejected = await request(borrower, "PATCH", path, changes)
    assert rejected.status_code == 403
    edited = await request(owner, "PATCH", path, changes)
    assert edited.status_code == 200, edited.text
    assert edited.json()["expires_at"] == listing["expires_at"]
    detail = await request(borrower, "GET", path)
    assert detail.json()["help_location"] == "Main library"

    cleared = await request(
        owner, "PATCH", path, edit_body(edited.json(), help_location=None)
    )
    assert cleared.status_code == 200, cleared.text
    assert cleared.json()["help_location"] is None


async def test_help_location_create_and_limit(owner: Account) -> None:
    listing = await help_request(owner, help_location="Library")
    assert listing["help_location"] == "Library"
    rejected = await publish_help(owner, help_location="x" * 201)
    assert rejected.status_code == 422, rejected.text
    assert rejected.headers["content-type"] == "application/problem+json"
    assert rejected.json()["code"] == "listing_help_location_invalid"
