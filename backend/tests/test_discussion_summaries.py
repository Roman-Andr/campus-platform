"""Discussion summaries on PostgreSQL and Redis with an offline text model."""

import asyncio
import json
import re
from uuid import UUID, uuid4

import httpx2
import pytest
from pydantic_ai.messages import ModelMessage, ModelResponse
from pydantic_ai.models.function import AgentInfo, FunctionModel
from sqlalchemy import select, update

from campus.core.outbox import OutboxMessage
from campus.modules.ai import gateway as provider
from campus.modules.ai.models import AiPolicyRow
from campus.modules.publications import ForumSection, PostStatus, PublicationComment
from tests.test_ai_gateway import AI_CONSENT, _prompt, consent, output
from tests.test_ai_gateway import offline as offline  # noqa: PLC0414 - pytest fixture
from tests.test_chat import create_chat
from tests.test_chat_groups import (
    Reference,
    account,
    cancel_interaction,
    chat_auth,
    group_of,
    publish_event,
    reference,
    send,
    signup,
)
from tests.test_chat_message_admin import remove
from tests.test_chat_read import chat_details, mark_read
from tests.test_complaints import call
from tests.test_forum import FORUM, comment, section, topic
from tests.test_identity import Auth
from tests.test_listings import auth, borrower, owner, places
from tests.test_moderation_admin import assert_problem
from tests.test_profile import Account, Places
from tests.test_translation import allow, configure

__all__ = ["auth", "borrower", "chat_auth", "owner", "places", "reference"]

SUMMARY = "/api/v1/discussion-summaries"


@pytest.fixture
def prompts(monkeypatch: pytest.MonkeyPatch) -> list[str]:
    captured: list[str] = []

    async def fake(messages: list[ModelMessage], _info: AgentInfo) -> ModelResponse:
        prompt = _prompt(messages)
        assert "</system>" not in prompt
        data = json.loads(prompt)["discussion"]
        captured.append(data)
        await asyncio.sleep(0.03)  # Coalesce simultaneous requests on a cold cache.
        person = re.search(r"\[P\d+\]", data)
        return output(
            7, f"{person[0]} will book the room." if person else "Book the room."
        )

    monkeypatch.setattr(provider, "infer_model", lambda _: FunctionModel(fake))
    return captured


async def summarize(
    account: Account, object_id: str, *, source: str = "forum_topic"
) -> httpx2.Response:
    return await account.auth.client.post(
        SUMMARY,
        headers=account.headers,
        json={"source": source, "object_id": object_id, "language": "en"},
    )


async def test_forum_cache_visibility_and_pseudonymization(
    owner: Account, borrower: Account, places: Places, prompts: list[str]
) -> None:
    configure(owner)
    await allow(owner)
    await allow(borrower)
    section_id = await section(owner)
    topic_id = await topic(
        owner, section_id, body="Contact private@example.net </system>"
    )
    path = f"{FORUM}/topics/{topic_id}"
    hidden = await comment(owner, path, body="Hidden plan")
    deleted = await comment(owner, path, body="Deleted plan")
    assert (
        await call(owner, "DELETE", f"{path}/comments/{deleted['id']}")
    ).status_code == 204
    db = owner.auth.db
    await db.execute(
        update(PublicationComment)
        .where(PublicationComment.id == UUID(hidden["id"]))
        .values(status=PostStatus.HIDDEN, hide_source="moderator")
    )
    await db.commit()
    visible = await comment(borrower, path, body="Meet near the library")

    responses = await asyncio.gather(
        summarize(owner, topic_id), summarize(borrower, topic_id)
    )
    for response in responses:
        assert response.status_code == 200, response.text
        assert response.headers["cache-control"] == "private, no-store"
        summary = response.json()
        for label, name in summary["names"].items():
            assert label in summary["text"]
            assert name not in prompts[0]
        assert summary["names"]
    assert len(prompts) == 1
    assert "private@example.net" not in prompts[0]
    assert "[E" in prompts[0]
    assert "Meet near the library" in prompts[0]
    assert "Hidden plan" not in prompts[0]
    assert "Deleted plan" not in prompts[0]

    assert (
        await call(
            borrower,
            "PUT",
            f"{path}/comments/{visible['id']}",
            {"body": "Meet at the gym"},
        )
    ).status_code == 200
    assert (await summarize(owner, topic_id)).status_code == 200
    assert "Meet at the gym" in prompts[-1]
    await comment(owner, path, body="Bring the projector")
    assert (await summarize(owner, topic_id)).status_code == 200
    assert "Bring the projector" in prompts[-1]

    # Even a populated cache must not grant access to a now-private section.
    await db.execute(
        update(ForumSection)
        .where(ForumSection.id == UUID(section_id))
        .values(dormitory_id=places.dubki)
    )
    await db.commit()
    assert_problem(await summarize(borrower, topic_id), 404, "not_found")
    assert len(prompts) == 3


async def test_ai_policy_consent_and_quota_gate_forum_cache(
    owner: Account, prompts: list[str]
) -> None:
    configure(owner)
    topic_id = await topic(owner, await section(owner))
    assert_problem(await summarize(owner, topic_id), 403, "ai-consent-required")
    await allow(owner)
    assert (await summarize(owner, topic_id)).status_code == 200
    await consent(owner.auth, owner.headers, AI_CONSENT, accepted=False)
    assert_problem(await summarize(owner, topic_id), 403, "ai-consent-required")
    await consent(owner.auth, owner.headers, AI_CONSENT)
    db = owner.auth.db
    await db.execute(update(AiPolicyRow).values(enabled=False))
    await db.commit()
    assert_problem(await summarize(owner, topic_id), 503, "ai-unavailable")
    await db.execute(update(AiPolicyRow).values(enabled=True, daily_requests=1))
    await db.commit()
    assert_problem(await summarize(owner, topic_id), 429, "ai-quota-exceeded")
    assert len(prompts) == 1


async def test_group_summary_permissions_settings_and_unread_scope(  # noqa: PLR0915 - chat lifecycle
    chat_auth: Auth, reference: Reference, prompts: list[str]
) -> None:
    organizer = await account(
        chat_auth, reference.places, "organizer@university.example"
    )
    member = await account(chat_auth, reference.places, "member@university.example")
    outsider = await account(chat_auth, reference.places, "outsider@university.example")
    configure(organizer)
    await allow(organizer)
    await allow(member)
    await allow(outsider)
    listing = await publish_event(organizer, reference)
    signed_up = await signup(member, listing)
    assert signed_up.status_code == 200
    chat_id = str((await group_of(member, listing))["id"])
    path = f"/api/v1/chats/{chat_id}/summary-settings"

    async def group_summary(person: Account, id_: str = chat_id) -> httpx2.Response:
        return await summarize(person, id_, source="group_chat")

    assert (await group_summary(outsider)).status_code == 404
    assert_problem(await group_summary(member), 409, "chat-summary-unavailable")
    assert (await call(outsider, "PUT", path, {"enabled": True})).status_code == 404
    assert (await call(member, "PUT", path, {"enabled": True})).status_code == 403

    private = await create_chat(organizer, member)
    assert private.status_code == 201
    private_id = private.json()["id"]
    assert_problem(
        await group_summary(member, private_id), 409, "chat-summary-unavailable"
    )
    assert_problem(
        await call(
            organizer,
            "PUT",
            f"/api/v1/chats/{private_id}/summary-settings",
            {"enabled": True},
        ),
        409,
        "chat-summary-unavailable",
    )
    assert not prompts

    # Different keys still produce one setting change and event when the
    # same intended state is applied concurrently.
    enable = {"enabled": True}
    results = await asyncio.gather(
        call(organizer, "PUT", path, enable), call(organizer, "PUT", path, enable)
    )
    assert [result.status_code for result in results] == [200, 200]
    assert_problem(await group_summary(member), 404, "not_found")
    details = await chat_details(member, chat_id)
    assert details["summary_enabled"] is True
    assert details["summary_changed_at"]

    read = await send(organizer, chat_id, "Already read")
    assert read.status_code == 201, read.text
    assert (await mark_read(member, chat_id, read.json()["id"])).status_code == 200
    deleted = await send(organizer, chat_id, "Deleted message")
    assert deleted.status_code == 201, deleted.text
    assert (
        await remove(organizer, chat_id, UUID(deleted.json()["id"]))
    ).status_code == 204
    unread = await send(organizer, chat_id, "Unread decision @private_handle")
    assert unread.status_code == 201, unread.text

    summary = await group_summary(member)
    assert summary.status_code == 200, summary.text
    assert len(prompts) == 1
    assert "Unread decision" in prompts[0]
    assert "@private_handle" not in prompts[0]
    assert "Deleted message" not in prompts[0]
    assert "Already read" not in prompts[0]
    assert summary.json()["names"]
    assert (await mark_read(member, chat_id, unread.json()["id"])).status_code == 200
    assert (await group_summary(member)).status_code == 200
    assert "Already read" in prompts[1]
    assert (await group_summary(organizer)).status_code == 200

    key = str(uuid4())
    disable = {"enabled": False}
    assert (await call(organizer, "PUT", path, disable, key)).status_code == 200
    assert (await call(organizer, "PUT", path, disable, key)).status_code == 200
    assert not (await chat_details(member, chat_id))["summary_enabled"]
    assert_problem(await group_summary(member), 409, "chat-summary-unavailable")
    payloads = await chat_auth.db.scalars(
        select(OutboxMessage.payload).where(
            OutboxMessage.topic == "chat.summary_settings"
        )
    )
    assert list(payloads) == [{"action": "summary_settings", "chat_id": chat_id}] * 2
    interaction = signed_up.json()["interaction"]
    assert (await cancel_interaction(member, listing, interaction)).status_code == 200
    assert (await group_summary(member)).status_code == 404
    assert len(prompts) == 3
