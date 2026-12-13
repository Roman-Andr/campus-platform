"""Isolation, paging, idempotency and erasure of owned assistant dialogues."""

import asyncio
import json
from collections.abc import AsyncIterator
from datetime import timedelta
from typing import Any
from uuid import UUID, uuid4

import pytest
import time_machine
from pydantic_ai.messages import ModelMessage
from pydantic_ai.models.function import AgentInfo, FunctionModel
from sqlalchemy import func, select, text

from campus.core import clock
from campus.core.anonymization import AccountAnonymized
from campus.modules.ai import gateway as provider
from campus.modules.ai.assistant import erase_assistant_history, purge_assistant_history
from campus.modules.ai.models import (
    AssistantAction,
    AssistantConversation,
    AssistantTurn,
)
from tests.database import run_alembic
from tests.test_ai_gateway import ready
from tests.test_assistant import URL as MESSAGES
from tests.test_assistant import configure, headers_for
from tests.test_identity import Auth
from tests.test_identity import auth as auth  # noqa: PLC0414

CONVERSATIONS = "/api/v1/me/assistant/conversations"


async def create(auth: Auth, headers: dict[str, str]) -> str:
    response = await auth.client.post(CONVERSATIONS, headers=headers)
    assert response.status_code == 201, response.text
    assert response.headers["Cache-Control"] == "private, no-store"
    return str(response.json()["id"])


async def turn(
    auth: Auth, headers: dict[str, str], text: str, conversation: str | None = None
) -> dict[str, Any]:
    response = await auth.client.post(
        MESSAGES,
        json={"text": text},
        params={"conversation_id": conversation} if conversation is not None else {},
        headers=headers,
    )
    assert response.status_code == 200, response.text
    frames = [
        json.loads(line[6:])
        for line in response.text.splitlines()
        if line.startswith("data: ")
    ]
    assert frames[-1]["event"] == "done", frames
    result: dict[str, Any] = frames[-1]["exchange"]
    return result


async def test_requests_history_cursors_and_model_context_are_thread_scoped(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    configure(auth)
    _, headers = await ready(auth)
    histories: list[str] = []

    async def stream(messages: list[ModelMessage], _: AgentInfo) -> AsyncIterator[str]:
        histories.append(repr(messages[:-1]))
        yield "Saved response."

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    same_key = headers_for(headers)
    legacy = await turn(auth, same_key, "LegacyOrange")
    other = await create(auth, headers_for(headers))
    first = await turn(auth, same_key, "OnlyOcean", other)
    assert (await turn(auth, same_key, "OnlyOcean", other)) == first
    assert legacy["id"] != first["id"]
    assert histories == ["[]", "[]"]
    await turn(auth, headers_for(headers), "OnlyForest", other)
    assert "OnlyOcean" in histories[-1]
    assert "LegacyOrange" not in histories[-1]
    await turn(auth, headers_for(headers), "LegacyRiver")
    assert "LegacyOrange" in histories[-1]
    assert "OnlyOcean" not in histories[-1]

    central = await auth.client.get(MESSAGES, headers=headers, params={"size": 1})
    assert central.status_code == 200
    assert central.json()["items"][0]["prompt"] == "LegacyRiver"
    old_cursor = central.json()["next_page"]
    assert old_cursor
    cross = await auth.client.get(
        MESSAGES,
        headers=headers,
        params={"conversation_id": other, "cursor": old_cursor},
    )
    assert cross.status_code == 400
    legacy_page = await auth.client.get(
        MESSAGES, headers=headers, params={"cursor": old_cursor}
    )
    assert [item["id"] for item in legacy_page.json()["items"]] == [legacy["id"]]


async def test_conversation_search_and_scoped_deletion_do_not_leak_history(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    configure(auth)
    _, headers = await ready(auth)
    _, outsider = await ready(auth, email="separate-member@university.example")

    async def stream(_: list[ModelMessage], _info: AgentInfo) -> AsyncIterator[str]:
        yield "Reply phrase."

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    key = headers_for(headers)
    ident, replayed = await asyncio.gather(create(auth, key), create(auth, key))
    assert ident == replayed
    rename = await auth.client.put(
        f"{CONVERSATIONS}/{ident}/title",
        headers=headers_for(headers),
        json={"title": "  Private plan  "},
    )
    assert rename.status_code == 204, rename.text
    await turn(auth, headers_for(headers), "IsolatedNeedle", ident)
    await turn(auth, headers_for(headers), "MainStay")
    for query in ("isolatedneedle", "private plan", "REPLY PHRASE"):
        response = await auth.client.get(
            CONVERSATIONS, headers=headers, params={"q": query}
        )
        assert response.status_code == 200
        assert any(
            row["id"] == ident and row["title"] == "Private plan"
            for row in response.json()["items"]
        )
        forbidden = await auth.client.get(
            CONVERSATIONS, headers=outsider, params={"q": query}
        )
        assert forbidden.json()["items"] == []
    assert (
        await auth.client.get(
            MESSAGES, headers=outsider, params={"conversation_id": ident}
        )
    ).status_code == 404
    assert (
        await auth.client.delete(
            f"{CONVERSATIONS}/{ident}", headers=headers_for(outsider)
        )
    ).status_code == 404

    clear = await auth.client.delete(
        MESSAGES, headers=headers_for(headers), params={"conversation_id": ident}
    )
    assert clear.status_code == 204, clear.text
    isolated = await auth.client.get(
        MESSAGES, headers=headers, params={"conversation_id": ident}
    )
    assert isolated.json()["items"] == []
    assert isolated.json()["conversation_id"] == ident
    assert isolated.json()["conversation_title"] == "Private plan"
    legacy = await auth.client.get(MESSAGES, headers=headers)
    assert [row["prompt"] for row in legacy.json()["items"]] == ["MainStay"]

    deleted = await auth.client.delete(
        f"{CONVERSATIONS}/{ident}", headers=headers_for(headers)
    )
    assert deleted.status_code == 204
    assert (
        await auth.client.get(
            MESSAGES, headers=headers, params={"conversation_id": ident}
        )
    ).status_code == 404
    search = await auth.client.get(
        CONVERSATIONS, headers=headers, params={"q": "Private plan"}
    )
    assert search.json()["items"] == []


async def test_assistant_account_erasure_removes_all_conversations(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    configure(auth)
    user, headers = await ready(auth)

    async def stream(_: list[ModelMessage], _info: AgentInfo) -> AsyncIterator[str]:
        yield "Saved response."

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    other = await create(auth, headers_for(headers))
    await turn(auth, headers_for(headers), "UserFirst", other)
    await turn(auth, headers_for(headers), "UserSecond")
    deleted = await create(auth, headers_for(headers))
    assert (
        await auth.client.delete(
            f"{CONVERSATIONS}/{deleted}", headers=headers_for(headers)
        )
    ).status_code == 204
    marker = await auth.db.get(AssistantConversation, UUID(deleted))
    assert marker is not None
    assert marker.deleted_at is not None
    async with auth.app.state.session_factory.begin() as session:
        await erase_assistant_history(session, AccountAnonymized(user, auth.settings))
    assert (
        await auth.db.scalar(
            select(func.count())
            .select_from(AssistantConversation)
            .where(AssistantConversation.user_id == user)
        )
        == 0
    )
    assert (
        await auth.db.scalar(
            select(func.count())
            .select_from(AssistantTurn)
            .where(AssistantTurn.user_id == user)
        )
        == 0
    )
    assert await auth.db.get(AssistantConversation, UUID(other)) is None


async def test_migration_preserves_legacy_turn_id_action_id_and_retry(
    auth: Auth, database_url: str, monkeypatch: pytest.MonkeyPatch
) -> None:
    configure(auth)

    def no_provider(_name: str) -> FunctionModel:
        pytest.fail("A legacy request replay must not query the provider")

    monkeypatch.setattr(provider, "infer_model", no_provider)
    user, headers = await ready(auth)
    await asyncio.to_thread(run_alembic, database_url, "downgrade", "772a00000001")
    turn_id, action_id, key = uuid4(), uuid4(), uuid4()
    now = clock.now()
    async with auth.app.state.session_factory.begin() as session:
        await session.execute(
            text("""
                INSERT INTO ai_assistant_turn
                  (id, user_id, request_key, prompt, answer, tokens,
                   created_at, updated_at)
                VALUES (:id, :user, :key, 'Legacy message', 'Legacy reply',
                        2, :now, :now)
                """),
            {"id": turn_id, "user": user, "key": key, "now": now},
        )
        await session.execute(
            text("""
                INSERT INTO ai_assistant_action
                  (id, turn_id, operation, parameters, target_id, target_label, state,
                   expires_at, created_at, updated_at)
                VALUES (:id, :turn, 'reserve_giveaway', '{}', :target,
                        'Original target', 'proposed', :expiry, :now, :now)
                """),
            {
                "id": action_id,
                "turn": turn_id,
                "target": uuid4(),
                "now": now,
                "expiry": now + timedelta(minutes=10),
            },
        )
    await asyncio.to_thread(run_alembic, database_url, "upgrade", "head")
    history = await auth.client.get(MESSAGES, headers=headers)
    assert history.status_code == 200, history.text
    (exchange,) = history.json()["items"]
    assert exchange["id"] == str(turn_id)
    assert exchange["actions"][0]["id"] == str(action_id)
    replay = await turn(auth, headers | {"Idempotency-Key": str(key)}, "Legacy message")
    assert replay["id"] == exchange["id"]
    assert replay["answer"] == exchange["answer"] == "Legacy reply"
    assert replay["actions"][0]["id"] == str(action_id)
    assert replay["actions"][0]["state"] == exchange["actions"][0]["state"]


async def test_conversation_limit_does_not_break_replay_or_default(auth: Auth) -> None:
    configure(auth, assistant_conversation_limit=1)
    _, headers = await ready(auth)
    original = headers_for(headers)
    conversation = await create(auth, original)
    assert await create(auth, original) == conversation
    limited = await auth.client.post(CONVERSATIONS, headers=headers_for(headers))
    assert limited.status_code == 409
    assert limited.json()["code"] == "assistant-conversation-limit"
    current = await auth.client.get(CONVERSATIONS, headers=headers)
    assert current.status_code == 200
    assert len(current.json()["items"]) == 2


async def test_pending_turn_in_one_conversation_does_not_block_or_clear_another(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    # Both synthetic turns reserve tokens while the first stream is pending.
    configure(auth, ai_daily_tokens=500_000)
    _, headers = await ready(auth)
    a = await create(auth, headers_for(headers))
    b = await create(auth, headers_for(headers))
    started, finish = asyncio.Event(), asyncio.Event()

    async def stream(messages: list[ModelMessage], _: AgentInfo) -> AsyncIterator[str]:
        if "WaitMarker" in repr(messages[-1]):
            started.set()
            await finish.wait()
        yield "Saved response."

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    waiting = asyncio.create_task(turn(auth, headers_for(headers), "WaitMarker", a))
    try:
        await asyncio.wait_for(started.wait(), timeout=5)
        assert (
            await asyncio.wait_for(
                turn(auth, headers_for(headers), "ShortMarker", b), timeout=5
            )
        )["prompt"] == "ShortMarker"
        result = await auth.client.delete(
            MESSAGES, headers=headers_for(headers), params={"conversation_id": b}
        )
        assert result.status_code == 204
        assert not waiting.done()
    finally:
        finish.set()
        await asyncio.wait_for(waiting, timeout=5)
    assert waiting.result()["prompt"] == "WaitMarker"


async def test_delayed_creation_retry_after_delete_cannot_resurrect_thread(
    auth: Auth,
) -> None:
    configure(auth, assistant_conversation_limit=1)
    _, headers = await ready(auth)
    create_headers = headers_for(headers)
    ident = await create(auth, create_headers)
    renamed = await auth.client.put(
        f"{CONVERSATIONS}/{ident}/title",
        headers=headers_for(headers),
        json={"title": "Erased private label"},
    )
    assert renamed.status_code == 204
    deleted = await auth.client.delete(
        f"{CONVERSATIONS}/{ident}", headers=headers_for(headers)
    )
    assert deleted.status_code == 204

    retry = await auth.client.post(CONVERSATIONS, headers=create_headers)
    assert retry.status_code == 404
    assert retry.json()["code"] == "not_found"
    assert "Erased private label" not in retry.text
    listing = await auth.client.get(CONVERSATIONS, headers=headers)
    (default,) = listing.json()["items"]
    assert default["is_default"] is True
    marker = await auth.db.get(AssistantConversation, UUID(ident))
    assert marker is not None
    assert marker.title is None
    assert marker.deleted_at is not None
    assert await create(auth, headers_for(headers)) != ident

    with time_machine.travel(
        clock.now() + auth.settings.idempotency_key_ttl, tick=False
    ):
        await purge_assistant_history(auth.app.state.session_factory, auth.settings)
    assert (
        await auth.db.get(AssistantConversation, UUID(ident), populate_existing=True)
        is None
    )


async def test_resolve_card_rejects_wrong_active_thread_but_keeps_legacy_binding(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    configure(auth)
    _, headers = await ready(auth)
    original = await create(auth, headers_for(headers))
    unrelated = await create(auth, headers_for(headers))

    async def stream(_: list[ModelMessage], _info: AgentInfo) -> AsyncIterator[str]:
        yield "Saved response."

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    exchange = await turn(auth, headers_for(headers), "OriginalPrompt", original)
    async with auth.app.state.session_factory.begin() as session:
        card = AssistantAction(
            turn_id=UUID(exchange["id"]),
            operation="reserve_giveaway",
            parameters={},
            target_id=uuid4(),
            target_label="Item",
            expires_at=clock.now() + timedelta(minutes=10),
        )
        session.add(card)
        await session.flush()
        card_id = card.id
    path = f"/api/v1/me/assistant/actions/{card_id}"
    denied = await auth.client.post(
        path + "/confirm",
        headers=headers_for(headers),
        params={"conversation_id": unrelated},
    )
    assert denied.status_code == 404, denied.text
    rejected = await auth.client.post(
        path + "/reject",
        headers=headers_for(headers),
        params={"conversation_id": original},
    )
    assert rejected.status_code == 200, rejected.text
    assert rejected.json()["state"] == "rejected"
    assert rejected.json()["id"] == str(card_id)
    legacy = await auth.client.post(path + "/reject", headers=headers_for(headers))
    assert legacy.status_code == 200, legacy.text
    assert legacy.json() == rejected.json()
