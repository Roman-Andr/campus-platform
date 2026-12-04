"""Reciprocal profile suggestions and directional dismissals on PostgreSQL."""

import asyncio
from base64 import urlsafe_b64decode
from datetime import timedelta
from typing import Any
from uuid import uuid4

import httpx2
import pytest
from fastapi import Request
from sqlalchemy import func, select, update

from campus.core import clock
from campus.modules.ai.read_tools import MemberReads
from campus.modules.identity import (
    AccountBlock,
    Block,
    HiddenSkillMatch,
    Role,
    RoleAssignment,
    Session,
    User,
)
from tests.test_identity import Auth
from tests.test_profile import Account, Places, auth, places
from tests.test_profile_details import call, tags
from tests.test_public_profile import new_account, set_privacy, user_id
from tests.web_app import CLIENT_HEADERS

__all__ = ["auth", "places", "tags"]

MATCHES = "/me/skill-matches"


async def set_skills(member: Account, *, can: list[str], wants: list[str]) -> None:
    response = await call(member, "PUT", "/me/skills", {"can": can, "wants": wants})
    assert response.status_code == 200, response.text


async def get_matches(member: Account, **query: Any) -> dict[str, Any]:
    response = await member.auth.client.get(
        "/api/v1" + MATCHES, headers=member.headers, params=query
    )
    assert response.status_code == 200, response.text
    page: dict[str, Any] = response.json()
    return page


async def hide(
    member: Account, candidate: Account, key: str | None = None
) -> httpx2.Response:
    return await call(member, "PUT", f"{MATCHES}/{user_id(candidate)}/hidden", key=key)


@pytest.fixture
async def pair(
    auth: Auth, places: Places, tags: dict[str, str]
) -> tuple[Account, Account]:
    viewer = await new_account(auth, "viewer@university.example", places)
    candidate = await new_account(auth, "other@university.example", places)
    await set_skills(viewer, can=[tags["python"]], wants=[tags["guitar"]])
    await set_skills(candidate, can=[tags["guitar"]], wants=[tags["python"]])
    return viewer, candidate


async def test_reciprocity_ranking_pagination_and_live_profile_edits(
    auth: Auth, places: Places, tags: dict[str, str], pair: tuple[Account, Account]
) -> None:
    viewer, recent = pair
    older = await new_account(auth, "older@university.example", places)
    best = await new_account(auth, "best@staff.example", places)
    one_way = await new_account(auth, "one-way@university.example", places)
    await set_skills(
        viewer,
        can=[tags["python"], tags["chess"], tags["guitar"]],
        wants=[tags["guitar"]],
    )
    await set_skills(older, can=[tags["guitar"]], wants=[tags["python"]])
    await set_skills(
        best, can=[tags["guitar"], tags["yoga"]], wants=[tags["python"], tags["chess"]]
    )
    await set_skills(one_way, can=[], wants=[tags["python"], tags["chess"]])

    # A later device refresh takes precedence over the order of registration.
    await auth.db.execute(
        update(Session)
        .where(Session.user_id == user_id(recent))
        .values(updated_at=clock.now() + timedelta(seconds=30))
    )
    await auth.db.commit()
    auth.app.state.settings = auth.settings.model_copy(
        update={"skill_match_preview_size": 1}
    )
    response = await call(viewer, "GET", f"{MATCHES}?preview=true", language="ru")
    assert response.status_code == 200, response.text
    assert response.headers["Content-Language"] == "ru"
    assert response.headers["Cache-Control"] == "private, no-store"
    preview = response.json()
    assert [match["id"] for match in preview["items"]] == [str(user_id(best))]
    (match,) = preview["items"]
    assert {tag["code"] for tag in match["wants"]} == {"python", "chess"}
    assert [(tag["code"], tag["name"]) for tag in match["can"]] == [
        ("guitar", "Гитара")
    ]
    assert match["avatar_url"] is None
    assert "email" not in match
    assert str(user_id(best)).encode() not in urlsafe_b64decode(preview["next_page"])

    second = await get_matches(viewer, cursor=preview["next_page"], size=1)
    assert [match["id"] for match in second["items"]] == [str(user_id(recent))]
    third = await get_matches(viewer, cursor=second["next_page"], size=1)
    assert [match["id"] for match in third["items"]] == [str(user_id(older))]
    assert third["next_page"] is None
    foreign = await call(recent, "GET", f"{MATCHES}?cursor={preview['next_page']}")
    assert foreign.status_code == 400
    assert foreign.json()["code"] == "invalid_cursor"
    invalid = await call(viewer, "GET", f"{MATCHES}?cursor=invalid")
    assert invalid.json()["code"] == "invalid_cursor"

    auth.app.state.settings = auth.settings.model_copy(
        update={"skill_match_min_matches": 3}
    )
    assert [match["id"] for match in (await get_matches(viewer))["items"]] == [
        str(user_id(best))
    ]
    await set_skills(best, can=[], wants=[tags["python"], tags["chess"]])
    assert (await get_matches(viewer))["items"] == []
    auth.app.state.settings = auth.settings
    await set_skills(viewer, can=[tags["python"]], wants=[])
    assert (await get_matches(viewer))["items"] == []


@pytest.mark.parametrize(
    "visibility",
    [
        "other_city",
        "no_city",
        "alumni",
        "former_employee",
        "blocked_by_viewer",
        "blocked_by_candidate",
        "administratively_blocked",
        "pending_deletion",
        "anonymized",
    ],
)
async def test_invisible_candidate_cannot_be_listed_or_dismissed(
    auth: Auth, places: Places, pair: tuple[Account, Account], visibility: str
) -> None:
    viewer, candidate = pair
    first, second = user_id(viewer), user_id(candidate)
    match visibility:
        case "blocked_by_viewer":
            auth.db.add(Block(blocker_id=first, blocked_id=second))
        case "blocked_by_candidate":
            auth.db.add(Block(blocker_id=second, blocked_id=first))
        case "administratively_blocked":
            auth.db.add(
                AccountBlock(
                    user_id=second, actor_id=first, decision_id=uuid4(), reason="test"
                )
            )
        case _:
            fields: dict[str, dict[str, Any]] = {
                "other_city": {
                    "city_id": places.perm,
                    "faculty_id": places.perm_faculty,
                    "dormitory_id": None,
                },
                "no_city": {
                    "city_id": None,
                    "faculty_id": None,
                    "dormitory_id": None,
                    "course": None,
                },
                "alumni": {"account_type": "alumni"},
                "former_employee": {"account_type": "former_employee"},
                "pending_deletion": {
                    "deletion_due_at": clock.now() + timedelta(days=1)
                },
                "anonymized": {"anonymized_at": clock.now()},
            }
            await auth.db.execute(
                update(User).where(User.id == second).values(**fields[visibility])
            )
    await auth.db.commit()

    assert (await get_matches(viewer))["items"] == []
    response = await hide(viewer, candidate)
    assert response.status_code == 404
    assert response.json()["code"] == "not_found"


@pytest.mark.parametrize(
    "kind",
    ["student", "employee", "alumni", "former_employee", *Role],
)
async def test_account_and_role_matrix(
    auth: Auth, places: Places, tags: dict[str, str], kind: str
) -> None:
    domain = (
        "staff.example"
        if kind in {"employee", "former_employee"}
        else ("university.example")
    )
    viewer = await new_account(
        auth,
        f"viewer@{domain}",
        places,
        kind if kind in {"alumni", "former_employee"} else None,
    )
    candidate = await new_account(auth, "candidate@university.example", places)
    if kind in set(Role):
        auth.db.add(
            RoleAssignment(
                user_id=user_id(viewer),
                role=kind,
                faculty_id=places.economics if kind == Role.HEADMAN else None,
            )
        )
        await auth.db.commit()
    await set_skills(viewer, can=[tags["python"]], wants=[tags["guitar"]])
    await set_skills(candidate, can=[tags["guitar"]], wants=[tags["python"]])
    assert (await set_privacy(candidate, "related")).status_code == 200
    permitted = kind not in {"alumni", "former_employee"}
    expected = [str(user_id(candidate))] if permitted else []
    assert [match["id"] for match in (await get_matches(viewer))["items"]] == expected
    assert (await hide(viewer, candidate)).status_code == (204 if permitted else 404)
    assert (await hide(viewer, viewer)).status_code == 404


async def test_dismissal_is_private_durable_and_idempotent(
    auth: Auth, pair: tuple[Account, Account]
) -> None:
    viewer, candidate = pair
    path = f"/api/v1{MATCHES}/{user_id(candidate)}/hidden"
    missing_key = await auth.client.put(path, headers=viewer.headers)
    assert missing_key.json()["code"] == "idempotency_key_missing"
    assert (await auth.client.get(f"/api/v1{MATCHES}")).status_code == 401
    anonymous = await auth.client.put(path, headers={"Idempotency-Key": str(uuid4())})
    assert anonymous.status_code == 401

    key = str(uuid4())
    left, right = await asyncio.gather(
        hide(viewer, candidate, key), hide(viewer, candidate)
    )
    assert (left.status_code, right.status_code) == (204, 204)
    replay = await hide(viewer, candidate, key)
    assert replay.headers["Idempotent-Replayed"] == "true"
    assert await auth.db.scalar(select(func.count()).select_from(HiddenSkillMatch)) == 1

    viewer = Account(
        auth,
        await auth.login(email="viewer@university.example", device_id=str(uuid4())),
    )
    assert (await get_matches(viewer))["items"] == []
    assert [match["id"] for match in (await get_matches(candidate))["items"]] == [
        str(user_id(viewer))
    ]


async def test_assistant_read_respects_the_members_dismissals(
    auth: Auth, pair: tuple[Account, Account]
) -> None:
    viewer, candidate = pair
    headers = [
        (key.lower().encode(), value.encode())
        for key, value in {**CLIENT_HEADERS, **viewer.headers}.items()
    ]
    reads = MemberReads(Request({"type": "http", "app": auth.app, "headers": headers}))
    assert "hide_skill_match" not in reads.catalog
    initial = await reads.get("list_skill_matches", {})
    assert initial is not None
    assert [match["id"] for match in initial["items"]] == [str(user_id(candidate))]
    assert (await hide(viewer, candidate)).status_code == 204
    assert await reads.get("list_skill_matches", {}) == {"items": [], "next_page": None}
