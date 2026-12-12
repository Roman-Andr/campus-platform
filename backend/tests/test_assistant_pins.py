"""Retained message-part pointers respect owner, dialogue, cap and history paging."""

import asyncio
from collections.abc import AsyncIterator
from datetime import timedelta
from typing import Any
from uuid import UUID

import pytest
from httpx2 import Response
from pydantic_ai.messages import ModelMessage
from pydantic_ai.models.function import AgentInfo, FunctionModel
from sqlalchemy import select

from campus.core import clock
from campus.core.anonymization import AccountAnonymized
from campus.modules.ai import gateway as provider
from campus.modules.ai.assistant import erase_assistant_history, purge_assistant_history
from campus.modules.ai.models import AssistantTurn
from tests.test_ai_gateway import ready
from tests.test_assistant import URL as MESSAGES
from tests.test_assistant import configure, headers_for, send
from tests.test_assistant_conversations import create
from tests.test_identity import Auth
from tests.test_identity import auth as auth  # noqa: PLC0414

PINS = "/api/v1/me/assistant/pins"


async def _history(
    auth: Auth, headers: dict[str, str], **query: str | int
) -> dict[str, Any]:
    response = await auth.client.get(MESSAGES, headers=headers, params=query)
    assert response.status_code == 200, response.text
    result: dict[str, Any] = response.json()
    return result


async def _seed(
    auth: Auth, user: UUID, conversation: str, *, count: int = 4
) -> list[str]:
    async with auth.app.state.session_factory.begin() as session:
        now = clock.now()
        turns = [
            AssistantTurn(
                user_id=user,
                conversation_id=UUID(conversation),
                created_at=now - timedelta(minutes=count - index),
                prompt=f"Prompt {index}",
                answer=f"Answer {index}",
                tokens=1,
            )
            for index in range(count)
        ]
        session.add_all(turns)
        await session.flush()
        return [str(turn.id) for turn in turns]


async def _mark(  # noqa: PLR0913 - test intent and request scope
    auth: Auth,
    headers: dict[str, str],
    turn_id: str,
    part: str,
    *,
    conversation: str | None = None,
    pinned: bool = True,
) -> Response:
    return await auth.client.request(
        "PUT" if pinned else "DELETE",
        f"{PINS}/{turn_id}/{part}",
        headers=headers,
        params={"conversation_id": conversation} if conversation else None,
    )


async def test_pin_message_parts_independently_with_replay_and_serialized_cap(
    auth: Auth,
) -> None:
    user, headers = await ready(auth)
    conversation = str((await _history(auth, headers))["conversation_id"])
    first, second, third, fourth = await _seed(auth, user, conversation)

    same_key = headers_for(headers)
    prompt = await _mark(auth, same_key, first, "prompt")
    assert prompt.status_code == 200, prompt.text
    assert prompt.headers["Cache-Control"] == "private, no-store"
    assert prompt.json()["items"][0]["preview"] == "Prompt 0"
    reply = await _mark(auth, headers_for(headers), first, "answer")
    assert reply.status_code == 200, reply.text
    assert {p["preview"] for p in reply.json()["items"]} == {"Prompt 0", "Answer 0"}

    for ident in (second, third):
        assert (
            await _mark(auth, headers_for(headers), ident, "prompt")
        ).status_code == 200
    raced = await asyncio.gather(
        _mark(auth, headers_for(headers), fourth, "prompt"),
        _mark(auth, headers_for(headers), fourth, "answer"),
    )
    assert sorted(response.status_code for response in raced) == [200, 409]
    final = (await _history(auth, headers))["pins"]
    assert len(final["items"]) == final["limit"] == 5
    replay = await _mark(auth, same_key, first, "prompt")
    assert replay.json() == final
    assert (
        next(item for item in final["items"] if item["preview"] == "Prompt 0")
        == (prompt.json()["items"][0])
    )
    remove_key = headers_for(headers)
    unpinned = await _mark(auth, remove_key, first, "prompt", pinned=False)
    assert unpinned.status_code == 200
    assert (await _mark(auth, remove_key, first, "prompt", pinned=False)).json() == (
        unpinned.json()
    )
    assert len(unpinned.json()["items"]) == 4
    assert any(pin["preview"] == "Answer 0" for pin in unpinned.json()["items"])


async def test_anchor_and_pins_are_private_originals_and_clear_with_history(
    auth: Auth,
) -> None:
    user, headers = await ready(auth)
    _, outsider = await ready(auth, email="pin-outsider@university.example")
    named = await create(auth, headers_for(headers))
    oldest, target, _, newest = await _seed(auth, user, named)
    mark = await _mark(auth, headers_for(headers), target, "answer", conversation=named)
    assert mark.status_code == 200, mark.text
    assert (await _history(auth, headers))["pins"]["items"] == []
    assert (
        await _mark(auth, headers_for(headers), target, "answer")
    ).status_code == 404
    assert (
        await _mark(auth, headers_for(outsider), target, "answer", conversation=named)
    ).status_code == 404
    assert (
        await auth.client.get(MESSAGES, headers=outsider, params={"anchor": target})
    ).status_code == 404

    latest = await _history(auth, headers, conversation_id=named, size=1)
    assert latest["items"][0]["id"] == newest
    window = await _history(auth, headers, conversation_id=named, anchor=target, size=1)
    assert window["items"][0]["id"] == target
    assert window["pins"]["items"][0]["turn_id"] == target
    older = await _history(
        auth, headers, conversation_id=named, cursor=window["next_page"]
    )
    assert [turn["id"] for turn in older["items"]] == [oldest]

    cleared = await auth.client.delete(
        MESSAGES, headers=headers_for(headers), params={"conversation_id": named}
    )
    assert cleared.status_code == 204
    assert (await _history(auth, headers, conversation_id=named))["pins"]["items"] == []
    assert (
        await auth.client.get(
            MESSAGES,
            headers=headers,
            params={"anchor": target, "conversation_id": named},
        )
    ).status_code == 404


async def test_expired_and_pending_parts_unavailable_and_erasure_removes_pins(
    auth: Auth,
) -> None:
    user, headers = await ready(auth)
    conversation = str((await _history(auth, headers))["conversation_id"])
    expired, pending, retained = await _seed(auth, user, conversation, count=3)
    async with auth.app.state.session_factory.begin() as session:
        old = await session.get(AssistantTurn, UUID(expired))
        running = await session.get(AssistantTurn, UUID(pending))
        assert old is not None
        assert running is not None
        old.created_at = clock.now() - auth.settings.assistant_history_retention
        old.prompt_pinned_at = clock.now()
        running.answer = None
        running.tokens = None

    for ident in (expired, pending):
        assert (
            await _mark(auth, headers_for(headers), ident, "answer")
        ).status_code == 404
    assert (await _history(auth, headers))["pins"]["items"] == []
    assert (
        await _mark(auth, headers_for(headers), retained, "answer")
    ).status_code == 200
    await purge_assistant_history(auth.app.state.session_factory, auth.settings)
    async with auth.app.state.session_factory.begin() as session:
        assert await session.get(AssistantTurn, UUID(expired)) is None
        await erase_assistant_history(session, AccountAnonymized(user, auth.settings))
        rows = await session.scalars(
            select(AssistantTurn).where(AssistantTurn.user_id == user)
        )
        assert rows.all() == []


async def test_photo_only_user_message_has_no_answer_to_pin(auth: Auth) -> None:
    user, headers = await ready(auth)
    conversation = str((await _history(auth, headers))["conversation_id"])
    (photo_message,) = await _seed(auth, user, conversation, count=1)
    async with auth.app.state.session_factory.begin() as session:
        photo_turn = await session.get(AssistantTurn, UUID(photo_message))
        assert photo_turn is not None
        photo_turn.prompt = ""
        photo_turn.answer = ""
        photo_turn.tokens = 0
    reply = await _mark(auth, headers_for(headers), photo_message, "answer")
    assert reply.status_code == 404
    prompt = await _mark(auth, headers_for(headers), photo_message, "prompt")
    assert prompt.status_code == 200
    assert prompt.json()["items"][0]["preview"] == ""


async def test_pins_do_not_add_old_turns_to_provider_context(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    configure(auth, assistant_context_messages=2)
    user, headers = await ready(auth)
    conversation = str((await _history(auth, headers))["conversation_id"])
    older, _ = await _seed(auth, user, conversation, count=2)
    assert (await _mark(auth, headers_for(headers), older, "prompt")).status_code == 200
    transmitted: list[str] = []

    async def stream(
        messages: list[ModelMessage], _info: AgentInfo
    ) -> AsyncIterator[str]:
        transmitted.append(repr(messages))
        yield "Synthetic answer."

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    assert (await send(auth, "Next question", headers_for(headers)))[-1][
        "event"
    ] == "done"
    assert len(transmitted) == 1
    assert "Prompt 1" in transmitted[0]
    assert "Prompt 0" not in transmitted[0]
