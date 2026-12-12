"""Chronological listing pages use a total order and keep each audience scoped."""

from typing import Any
from urllib.parse import urlencode
from uuid import UUID

import time_machine

from campus.core import clock
from tests.test_listings import (
    auth,
    borrower,
    move,
    owner,
    places,
    publish,
    request,
    reserve,
    staff,
)
from tests.test_profile import Account

__all__ = ["auth", "borrower", "owner", "places", "staff"]


async def page_items(account: Account, path: str) -> list[dict[str, Any]]:
    items: list[dict[str, Any]] = []
    seen: set[str] = set()
    params: dict[str, str] = {"size": "1"}
    while True:
        response = await request(account, "GET", f"{path}?{urlencode(params)}")
        assert response.status_code == 200, response.text
        body = response.json()
        items.extend(body["items"])
        cursor = body["next_page"]
        if cursor is None:
            return items
        assert cursor not in seen
        seen.add(cursor)
        params["cursor"] = cursor


async def test_chronological_pages_keep_ties_ordered_and_history_private(
    owner: Account, borrower: Account, staff: Account
) -> None:
    with time_machine.travel(clock.now(), tick=False):
        first = await publish(owner, title="First", audience="community")
        second = await publish(owner, title="Second", audience="community")
        reservation = await reserve(borrower, first)
        assert reservation.status_code == 201, reservation.text
        original = reservation.json()
        assert (await move(borrower, first, original, "cancelled")).status_code == 200
        replacement = await reserve(staff, first)
        assert replacement.status_code == 201, replacement.text
        other = await reserve(borrower, second)
        assert other.status_code == 201, other.text

    paths = [
        (owner, "/mine", [first["id"], second["id"]]),
        (borrower, "/reservations/mine", [original["id"], other.json()["id"]]),
        (
            owner,
            f"/{first['id']}/interactions",
            [original["id"], replacement.json()["id"]],
        ),
    ]
    for account, path, expected in paths:
        items = await page_items(account, path)
        assert [item["id"] for item in items] == sorted(
            expected, key=UUID, reverse=True
        )

    for path, includes_other in [
        (f"/{first['id']}/events", True),
        (f"/{first['id']}/interactions/{original['id']}/events", False),
    ]:
        owned = await page_items(owner, path)
        borrower_rows = await page_items(borrower, path)
        assert len(owned) > 1
        assert (
            any(row["interaction_id"] == replacement.json()["id"] for row in owned)
            is includes_other
        )
        for rows in (owned, borrower_rows):
            assert len({row["created_at"] for row in rows}) == 1
            ids = [row["id"] for row in rows]
            assert ids == sorted(ids, key=UUID)
        assert borrower_rows == [
            row for row in owned if row["interaction_id"] in (None, original["id"])
        ]
