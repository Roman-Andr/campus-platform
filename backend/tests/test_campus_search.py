"""Campus search acceptance against PostgreSQL with offline embeddings."""

from typing import Any
from uuid import UUID

import pytest
from sqlalchemy import update

from campus.core import clock
from campus.core.tasks import WorkerResources
from campus.modules.ai.models import AiPolicyRow
from campus.modules.forum.indexing import refresh_forum_embeddings
from campus.modules.identity import AreaKind, SkillTag, User
from campus.modules.profiles.skill_embeddings import refresh_skill_embeddings
from campus.modules.publications import Publication, PublicationComment
from campus.modules.reference.indexing import refresh_reference
from tests.affiliation_helpers import account_id, confirm_areas
from tests.test_ai_gateway import AI_CONSENT, consent
from tests.test_campus_reference import (
    ReferenceStorage,
    administrator,
    storage,
    upload,
)
from tests.test_complaints import call
from tests.test_forum import FORUM, PANEL, comment, section, topic
from tests.test_listing_semantic_search import (
    OLD,
    OfflineEmbeddings,
    grant_ai,
    offline,
)
from tests.test_listings import auth, borrower, owner, places, staff
from tests.test_profile import Account, Places
from tests.test_skill_matches import set_skills

__all__ = [
    "administrator",
    "auth",
    "borrower",
    "offline",
    "owner",
    "places",
    "staff",
    "storage",
]


async def search(member: Account, scope: str, q: str, **params: Any) -> dict[str, Any]:
    result = await member.auth.client.get(
        "/api/v1/campus-search",
        headers=member.headers | {"Accept-Language": "en"},
        params={"scope": scope, "q": q} | params,
    )
    assert result.status_code == 200, result.text
    return dict(result.json())


def ids(page: dict[str, Any]) -> set[str]:
    return {item["id"] for item in page["items"]}


@pytest.fixture
def worker(
    owner: Account,
    offline: OfflineEmbeddings,  # noqa: ARG001 - installs the offline provider
) -> WorkerResources:
    settings = owner.auth.app.state.settings.model_copy(
        update={
            "ai_model": "openai:offline",
            "ai_embedding_model": OLD,
            "ai_embedding_reserve_tokens": 100_000,
        }
    )
    owner.auth.app.state.settings = settings
    sessions = owner.auth.app.state.session_factory
    return WorkerResources(settings, sessions.kw["bind"], sessions)


async def test_forum_topics_replies_edits_and_cursor(
    owner: Account,
    borrower: Account,
    worker: WorkerResources,
    offline: OfflineEmbeddings,
) -> None:
    await grant_ai(owner)
    await grant_ai(borrower)
    section_id = await section(owner)
    topic_id = await topic(owner, section_id, title="Bicycle rental", body="Details.")
    path = f"{FORUM}/topics/{topic_id}"
    reply_id = (await comment(borrower, path, body="Bikes are free."))["id"]
    await refresh_forum_embeddings(worker)
    await refresh_forum_embeddings(worker)
    assert len([entry for entry in offline.calls if entry[1] == "document"]) == 2

    assert ids(await search(borrower, "forum", "rental")) == {topic_id}
    assert ids(await search(borrower, "forum", "free")) == {reply_id}
    first = await search(borrower, "forum", "cycling", size=1)
    second = await search(
        borrower, "forum", "cycling", size=1, cursor=first["next_page"]
    )
    assert ids(first) | ids(second) == {topic_id, reply_id}
    assert ids(first) & ids(second) == set()
    assert second["next_page"] is None
    assert len([entry for entry in offline.calls if entry[1] == "query"]) == 3

    edited = await call(
        borrower, "PUT", f"{path}/comments/{reply_id}", {"body": "Поезда ходят утром."}
    )
    assert edited.status_code == 200, edited.text
    assert ids(await search(borrower, "forum", "cycling")) == {topic_id}
    assert ids(await search(borrower, "forum", "поезд")) == {reply_id}
    await refresh_forum_embeddings(worker)
    assert len([entry for entry in offline.calls if entry[1] == "document"]) == 3


async def test_forum_visibility_is_live_for_both_branches(
    owner: Account,
    borrower: Account,
    administrator: Account,
    places: Places,
    worker: WorkerResources,
) -> None:
    await grant_ai(owner)
    await grant_ai(borrower)
    await confirm_areas(owner, AreaKind.DORMITORY)
    area = await call(
        administrator,
        "POST",
        f"{PANEL}/sections",
        {"name": "Dorm", "name_ru": "Общежитие", "dormitory_id": str(places.dubki)},
    )
    assert area.status_code == 201, area.text
    private = await topic(owner, area.json()["id"], title="Bicycle lockers")
    public = await topic(owner, await section(owner), title="Bicycle parking")
    path = f"{FORUM}/topics/{public}"
    hidden = (await comment(owner, path, body="Bicycle inspection"))["id"]
    deleted = (await comment(owner, path, body="Bicycle accessories"))["id"]
    await refresh_forum_embeddings(worker)
    await owner.auth.db.execute(
        update(PublicationComment)
        .where(PublicationComment.id == UUID(hidden))
        .values(status="hidden", hide_source="moderator")
    )
    await owner.auth.db.commit()
    assert (
        await call(owner, "DELETE", f"{path}/comments/{deleted}")
    ).status_code == 204
    for q in ("Bicycle", "cycling"):
        assert ids(await search(borrower, "forum", q)) == {public}
        assert ids(await search(owner, "forum", q)) == {private, public}
    first = await search(owner, "forum", "cycling", size=1)
    unseen = ({private, public} - ids(first)).pop()
    await owner.auth.db.execute(
        update(Publication)
        .where(Publication.id == UUID(unseen))
        .values(status="deleted", deleted_at=clock.now())
    )
    await owner.auth.db.commit()
    assert (await search(owner, "forum", "cycling", cursor=first["next_page"]))[
        "items"
    ] == []


async def test_skill_search_uses_teaching_tags_and_privacy(
    owner: Account, borrower: Account, staff: Account, worker: WorkerResources
) -> None:
    await grant_ai(borrower)
    tags = [
        SkillTag(
            code="bicycle-search",
            name_en="Bicycle repair",
            name_ru="Bicycle — ремонт велосипедов",
        ),
        SkillTag(
            code="bikes-search",
            name_en="Bikes maintenance",
            name_ru="Bikes — обслуживание велосипедов",
        ),
    ]
    owner.auth.db.add_all(tags)
    await owner.auth.db.commit()
    tag_ids = [str(tag.id) for tag in tags]
    await set_skills(owner, can=tag_ids, wants=[])
    await set_skills(staff, can=[], wants=tag_ids)
    await refresh_skill_embeddings(worker)

    teacher = str(account_id(owner))
    assert ids(await search(borrower, "skills", "repair")) == {teacher}
    assert ids(await search(borrower, "skills", "ремонт")) == {teacher}
    semantic = await search(borrower, "skills", "cycling")
    assert ids(semantic) == {teacher}
    assert len(semantic["items"]) == 1
    assert semantic["items"][0]["snippet"] in {"Bicycle repair", "Bikes maintenance"}
    await owner.auth.db.execute(
        update(User).where(User.id == account_id(owner)).values(area_privacy="related")
    )
    await owner.auth.db.commit()
    for q in ("repair", "cycling"):
        assert (await search(borrower, "skills", q))["items"] == []


@pytest.mark.parametrize("fallback", ["consent", "disabled", "provider", "timeout"])
async def test_reference_matches_without_generation_and_fallback(  # noqa: PLR0913, PLR0917
    owner: Account,
    borrower: Account,
    administrator: Account,
    storage: ReferenceStorage,
    worker: WorkerResources,
    offline: OfflineEmbeddings,
    fallback: str,
) -> None:
    await grant_ai(administrator)
    await grant_ai(borrower)
    await grant_ai(owner)
    path = await upload(administrator, storage, b"Bicycle locker policy")
    completed = await call(administrator, "POST", path)
    assert completed.status_code == 204, completed.text
    topic_id = await topic(owner, await section(owner), title="Bicycle repair")
    topic_path = f"{FORUM}/topics/{topic_id}"
    reply = await comment(owner, topic_path, body="The workshop is open.")
    solved = await call(
        owner, "PATCH", f"{topic_path}/flags", {"accepted_comment_id": reply["id"]}
    )
    assert solved.status_code == 200
    await refresh_reference(worker)

    lexical = await search(borrower, "reference", "Bicycle")
    assert {item["topic_id"] for item in lexical["items"]} == {None, topic_id}
    assert ids(await search(borrower, "reference", "cycling")) == ids(lexical)
    assert (
        await call(owner, "PATCH", f"{topic_path}/flags", {"solved": False})
    ).status_code == 200

    if fallback == "consent":
        await consent(owner.auth, borrower.headers, AI_CONSENT, accepted=False)
    elif fallback == "disabled":
        await owner.auth.db.execute(update(AiPolicyRow).values(enabled=False))
        await owner.auth.db.commit()
    elif fallback == "provider":
        offline.fail_query = True
    else:
        offline.delay_query = True
    found = await search(borrower, "reference", "Bicycle")
    assert [item["snippet"] for item in found["items"]] == ["Bicycle locker policy"]
    assert (await search(borrower, "reference", "cycling"))["items"] == []
