"""Reciprocal profile suggestions and directional dismissals on PostgreSQL."""

import asyncio
from base64 import urlsafe_b64decode
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import timedelta
from typing import Any
from uuid import UUID, uuid4

import httpx2
import pytest
import time_machine
from fastapi import Request
from pydantic import AnyHttpUrl, SecretStr
from pydantic_ai import models
from pydantic_ai.embeddings import TestEmbeddingModel
from pydantic_ai.embeddings.result import EmbeddingResult, EmbedInputType
from pydantic_ai.embeddings.settings import EmbeddingSettings
from sqlalchemy import func, select, update

from campus.core import clock
from campus.core.tasks import WorkerResources
from campus.modules.ai import gateway
from campus.modules.ai.models import (
    AiPolicyRow,
    DailyUsage,
    MonthlyUsage,
    RequestCharge,
    ServiceDailyUsage,
)
from campus.modules.ai.read_tools import MemberReads
from campus.modules.identity import (
    AccountBlock,
    Block,
    HiddenSkillMatch,
    Role,
    RoleAssignment,
    Session,
    SkillTag,
    User,
)
from campus.modules.profiles.skill_embeddings import (
    SkillEmbedding,
    refresh_skill_embeddings,
)
from tests.test_ai_gateway import AI_CONSENT, CROSS_BORDER, consent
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


CATALOGUE = {
    "calculus": ("Матан", "Calculus", [1.0, 0.0, 0.0]),
    "higher-math": ("Высшая математика", "Higher mathematics", [1.0, 0.0, 0.0]),
    "git": ("Гит", "Git", [0.0, 1.0, 0.0]),
    "version-control": ("Контроль версий", "Version control", [0.0, 1.0, 0.0]),
    "flute": ("Флейта", "Flute", [0.0, 0.0, 1.0]),
}
EMBEDDING_TOKENS = 20


@dataclass
class Catalogue:
    tags: dict[str, str]
    calls: list[str]
    resources: WorkerResources


@pytest.fixture
async def catalogue(auth: Auth, monkeypatch: pytest.MonkeyPatch) -> Catalogue:
    calls: list[str] = []
    vectors = {f"{ru}\n{en}": vector for ru, en, vector in CATALOGUE.values()}
    vectors["Матан\nMathematical analysis"] = CATALOGUE["calculus"][2]

    class Model(TestEmbeddingModel):
        async def embed(
            self,
            inputs: str | Sequence[str],
            *,
            input_type: EmbedInputType,
            settings: EmbeddingSettings | None = None,
        ) -> EmbeddingResult:
            assert isinstance(inputs, str)
            assert input_type == "document"
            calls.append(inputs)
            result = await super().embed(
                inputs, input_type=input_type, settings=settings
            )
            result.embeddings = [vectors[inputs]]
            result.usage.input_tokens = EMBEDDING_TOKENS
            return result

    monkeypatch.setattr(models, "ALLOW_MODEL_REQUESTS", False)
    monkeypatch.setattr(gateway, "infer_embedding_model", lambda *_a, **_kw: Model())
    settings = auth.settings.model_copy(
        update={
            "ai_model": "openai:offline",
            "ai_embedding_model": "openai:offline-skill-tags",
            "ai_monthly_tokens": 1_000,
            "ai_embedding_reserve_tokens": 200,
        }
    )
    auth.app.state.settings = settings
    session_factory = auth.app.state.session_factory
    references = [
        SkillTag(code=code, name_ru=ru, name_en=en)
        for code, (ru, en, _) in CATALOGUE.items()
    ]
    auth.db.add_all(references)
    await auth.db.commit()
    return Catalogue(
        {tag.code: str(tag.id) for tag in references},
        calls,
        WorkerResources(settings, session_factory.kw["bind"], session_factory),
    )


async def grant_semantics(member: Account) -> None:
    await consent(member.auth, member.headers, CROSS_BORDER)
    await consent(member.auth, member.headers, AI_CONSENT)


async def assign_semantic_skills(
    viewer: Account, candidate: Account, catalogue: Catalogue
) -> None:
    tags = catalogue.tags
    await set_skills(viewer, can=[tags["git"]], wants=[tags["calculus"]])
    await set_skills(
        candidate, can=[tags["higher-math"]], wants=[tags["version-control"]]
    )


@pytest.fixture
async def semantic_pair(
    auth: Auth, places: Places, catalogue: Catalogue
) -> tuple[Account, Account]:
    viewer = await new_account(auth, "viewer@university.example", places)
    candidate = await new_account(auth, "candidate@university.example", places)
    await grant_semantics(viewer)
    await assign_semantic_skills(viewer, candidate, catalogue)
    await refresh_skill_embeddings(catalogue.resources)
    return viewer, candidate


async def test_semantic_boundary_reciprocity_and_exact_preference(
    auth: Auth, catalogue: Catalogue, semantic_pair: tuple[Account, Account]
) -> None:
    viewer, candidate = semantic_pair
    tags = catalogue.tags
    settings = catalogue.resources.settings
    auth.app.state.settings = settings.model_copy(
        update={"skill_match_min_similarity": 1}
    )
    response = await call(viewer, "GET", MATCHES, language="ru")
    (match,) = response.json()["items"]
    (can,) = match["can"]
    (wants,) = match["wants"]
    assert (can["name"], can["viewer_tag_name"]) == ("Высшая математика", "Матан")
    assert (wants["code"], wants["viewer_tag_name"]) == ("version-control", "Гит")

    # Orthogonal tags are too far at the configured threshold, so this
    # forward-only match drops out. Similarity exactly zero qualifies at zero.
    await set_skills(candidate, can=[tags["higher-math"]], wants=[tags["flute"]])
    assert (await get_matches(viewer))["items"] == []
    auth.app.state.settings = settings.model_copy(
        update={"skill_match_min_similarity": 0}
    )
    assert (await get_matches(viewer))["items"]

    # The candidate's one teaching tag still contributes only once when
    # several viewer tags qualify, and the exact edge wins.
    await set_skills(
        viewer, can=[tags["flute"]], wants=[tags["higher-math"], tags["calculus"]]
    )
    (match,) = (await get_matches(viewer))["items"]
    assert match["can"][0]["viewer_tag_name"] is None
    assert match["wants"][0]["viewer_tag_name"] is None
    auth.app.state.settings = settings.model_copy(update={"skill_match_min_matches": 3})
    assert (await get_matches(viewer))["items"] == []


async def test_missing_vectors_configuration_and_consent_use_exact_matches(
    auth: Auth, places: Places, catalogue: Catalogue
) -> None:
    viewer = await new_account(auth, "viewer@university.example", places)
    candidate = await new_account(auth, "candidate@university.example", places)
    exact = await new_account(auth, "exact@university.example", places)
    tags = catalogue.tags
    await assign_semantic_skills(viewer, candidate, catalogue)
    await set_skills(exact, can=[tags["calculus"]], wants=[tags["git"]])
    await grant_semantics(viewer)

    auth.app.state.settings = auth.settings
    baseline = await get_matches(viewer)
    (match,) = baseline["items"]
    assert match["id"] == str(user_id(exact))
    assert match["can"][0]["viewer_tag_name"] is None

    auth.app.state.settings = catalogue.resources.settings
    assert await get_matches(viewer) == baseline
    await refresh_skill_embeddings(catalogue.resources)
    assert len((await get_matches(viewer))["items"]) == 2
    await consent(auth, viewer.headers, AI_CONSENT, accepted=False)
    assert await get_matches(viewer) == baseline


@pytest.mark.parametrize("local", [True, False])
async def test_embedding_only_skill_matches_respect_consent_and_admin_policy(
    auth: Auth, places: Places, catalogue: Catalogue, local: bool
) -> None:
    settings = catalogue.resources.settings.model_copy(
        update={
            "ai_model": "",
            "ai_embedding_base_url": AnyHttpUrl("https://embeddings.invalid/v1"),
            "ai_embedding_api_key": SecretStr("stub"),
            "ai_embedding_local": local,
        }
    )
    resources = WorkerResources(
        settings, catalogue.resources.engine, catalogue.resources.sessions
    )
    auth.app.state.settings = settings
    viewer = await new_account(auth, "viewer@university.example", places)
    candidate = await new_account(auth, "candidate@university.example", places)
    await assign_semantic_skills(viewer, candidate, catalogue)

    await refresh_skill_embeddings(resources)
    assert len(catalogue.calls) == len(CATALOGUE)
    assert bool((await get_matches(viewer))["items"]) is local
    await grant_semantics(viewer)
    assert len((await get_matches(viewer))["items"]) == 1
    month = clock.now().date().replace(day=1)
    monthly = await auth.db.get(MonthlyUsage, month)
    if local:
        assert monthly is None
    if monthly is None:
        monthly = MonthlyUsage(month=month)
        auth.db.add(monthly)
    monthly.chat_tokens = resources.settings.ai_monthly_tokens - (
        monthly.embedding_tokens or 0
    )
    await auth.db.commit()
    assert bool((await get_matches(viewer))["items"]) is local

    policy = await auth.db.get_one(AiPolicyRow, 1)
    policy.enabled = False
    await auth.db.commit()
    assert (await get_matches(viewer))["items"] == []


async def test_schedule_indexes_changes_once_and_recovers_next_month(
    auth: Auth, catalogue: Catalogue, semantic_pair: tuple[Account, Account]
) -> None:
    viewer, _ = semantic_pair
    resources = catalogue.resources
    calculus = UUID(catalogue.tags["calculus"])
    month = clock.now().date().replace(day=1)
    usage = await auth.db.get_one(MonthlyUsage, month)
    billed = len(CATALOGUE) * EMBEDDING_TOKENS
    assert usage.embedding_tokens == billed
    assert usage.embedding_reserved == 0
    assert await auth.db.scalar(select(func.count()).select_from(DailyUsage)) == 0
    assert (
        await auth.db.get_one(ServiceDailyUsage, clock.now().date())
    ).embedding_tokens == billed
    charges = await auth.db.scalars(select(RequestCharge))
    assert [(charge.embedding, charge.input_tokens) for charge in charges] == [
        (True, EMBEDDING_TOKENS)
    ] * len(CATALOGUE)
    assert set(catalogue.calls) == {f"{ru}\n{en}" for ru, en, _ in CATALOGUE.values()}
    await refresh_skill_embeddings(resources)
    assert len(catalogue.calls) == len(CATALOGUE)

    usage.chat_tokens = resources.settings.ai_monthly_tokens - billed
    await auth.db.commit()
    # Exhaustion also falls back while all of the stored vectors are current.
    assert (await get_matches(viewer))["items"] == []
    await auth.db.execute(
        update(SkillTag)
        .where(SkillTag.id == calculus)
        .values(name_en="Mathematical analysis")
    )
    await auth.db.commit()
    await refresh_skill_embeddings(resources)
    assert len(catalogue.calls) == len(CATALOGUE)
    old = await auth.db.get_one(SkillEmbedding, calculus)
    old_hash = old.text_hash

    next_month = (month + timedelta(days=32)).replace(day=1)
    with time_machine.travel(next_month, tick=False):
        current_viewer = Account(
            auth,
            await auth.login(email="viewer@university.example", device_id=str(uuid4())),
        )
        # The stale vector stays unusable after the quota resets.
        assert (await get_matches(current_viewer))["items"] == []
        await asyncio.gather(
            refresh_skill_embeddings(resources), refresh_skill_embeddings(resources)
        )
        assert catalogue.calls[len(CATALOGUE) :] == ["Матан\nMathematical analysis"]
        await auth.db.refresh(old)
        assert old.text_hash != old_hash
        new_usage = await auth.db.get_one(MonthlyUsage, next_month)
        assert new_usage.embedding_tokens == EMBEDDING_TOKENS
        assert new_usage.embedding_reserved == 0
        assert (await get_matches(current_viewer))["items"]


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
    auth: Auth, places: Places, semantic_pair: tuple[Account, Account], visibility: str
) -> None:
    viewer, candidate = semantic_pair
    assert (await get_matches(viewer))["items"]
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
    auth: Auth, places: Places, catalogue: Catalogue, kind: str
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
    await grant_semantics(viewer)
    await assign_semantic_skills(viewer, candidate, catalogue)
    await refresh_skill_embeddings(catalogue.resources)
    assert (await set_privacy(candidate, "related")).status_code == 200
    permitted = kind not in {"alumni", "former_employee"}
    expected = [str(user_id(candidate))] if permitted else []
    assert [match["id"] for match in (await get_matches(viewer))["items"]] == expected
    assert (await hide(viewer, candidate)).status_code == (204 if permitted else 404)
    assert (await get_matches(viewer))["items"] == []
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
