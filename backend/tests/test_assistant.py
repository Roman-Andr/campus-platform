"""Private dialogue persistence, streaming and gateway failures."""

import asyncio
import json
from collections.abc import AsyncIterator
from typing import Any
from uuid import uuid4

import pytest
import time_machine
from pydantic_ai.exceptions import ModelHTTPError
from pydantic_ai.messages import (
    ModelMessage,
    ModelRequest,
    ModelResponse,
    UserPromptPart,
)
from pydantic_ai.models.function import AgentInfo, FunctionModel
from pydantic_ai.models.test import TestModel
from sqlalchemy import update
from starlette.types import Message

from campus.core import clock
from campus.modules.ai import gateway as provider
from campus.modules.ai.assistant import purge_assistant_history
from campus.modules.ai.models import AiPolicyRow
from tests.test_ai_gateway import login, ready
from tests.test_ai_gateway import offline as offline  # noqa: PLC0414
from tests.test_identity import Auth
from tests.test_identity import auth as auth  # noqa: PLC0414
from tests.web_app import CLIENT_HEADERS

URL = "/api/v1/me/assistant/messages"


def configure(auth: Auth, **overrides: Any) -> None:
    auth.app.state.settings = auth.settings.model_copy(
        update={"ai_model": "offline-test", **overrides}
    )


def headers_for(headers: dict[str, str]) -> dict[str, str]:
    return {**headers, "Idempotency-Key": str(uuid4())}


async def send(auth: Auth, text: str, headers: dict[str, str]) -> list[dict[str, Any]]:
    response = await auth.client.post(URL, json={"text": text}, headers=headers)
    assert response.status_code == 200, response.text
    assert response.headers["content-type"].startswith("text/event-stream")
    assert response.headers["x-accel-buffering"] == "no"
    return [
        json.loads(line[6:])
        for line in response.text.splitlines()
        if line.startswith("data: ")
    ]


async def test_streams_while_provider_is_waiting_and_clear_wins(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    configure(auth)
    _, headers = await ready(auth)
    first = asyncio.Event()
    finish = asyncio.Event()
    output: list[bytes] = []
    invoked = False

    async def stream(messages: list[ModelMessage], _: AgentInfo) -> AsyncIterator[str]:
        nonlocal invoked
        invoked = True
        request = messages[-1]
        assert isinstance(request, ModelRequest)
        part = request.parts[-1]
        assert isinstance(part, UserPromptPart)
        assert part.content == "Hello [P1]"
        yield "Hi [P"
        await finish.wait()
        yield "1]!"

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    wire_headers = {
        **CLIENT_HEADERS,
        **headers_for(headers),
        "Content-Type": "application/json",
    }

    async def receive() -> Message:
        return {
            "type": "http.request",
            "body": json.dumps({"text": "Hello Иван"}).encode(),
        }

    async def send_wire(message: Message) -> None:
        if message["type"] == "http.response.body" and message["body"]:
            output.append(message["body"])
            first.set()

    request = asyncio.create_task(
        auth.app(
            {
                "type": "http",
                "asgi": {"version": "3.0", "spec_version": "2.4"},
                "scheme": "http",
                "path": URL,
                "raw_path": URL.encode(),
                "query_string": b"",
                "headers": [
                    (key.lower().encode(), value.encode())
                    for key, value in wire_headers.items()
                ],
                "method": "POST",
                "server": ("test", 80),
                "client": ("127.0.0.1", 12345),
            },
            receive,
            send_wire,
        )
    )
    try:
        await asyncio.wait_for(first.wait(), timeout=3)
        assert invoked
        assert not request.done()
        assert json.loads(output[0].splitlines()[1][6:]) == {
            "event": "delta",
            "text": "Hi ",
        }
        busy = await auth.client.post(
            URL, json={"text": "Next"}, headers=headers_for(headers)
        )
        assert busy.status_code == 409
        assert busy.json()["code"] == "assistant-busy"
        async with auth.peer("127.0.0.2") as second_device:
            cleared = await second_device.delete(URL, headers=headers_for(headers))
            assert cleared.status_code == 204, cleared.text
    finally:
        finish.set()
        await request

    frames = [json.loads(part.splitlines()[1][6:]) for part in output]
    assert frames[1] == {"event": "delta", "text": "Иван!"}
    assert frames[-1]["problem"]["code"] == "assistant-cleared"
    assert (await auth.client.get(URL, headers=headers)).json()["items"] == []


async def test_history_replay_isolation_context_and_clear(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    configure(auth, assistant_context_messages=2, assistant_context_tokens=256)
    _, headers = await ready(auth)
    _, other = await ready(auth, email="other@university.example")
    seen: list[list[ModelMessage]] = []

    async def stream(messages: list[ModelMessage], _: AgentInfo) -> AsyncIterator[str]:
        seen.append(messages)
        yield "Saved answer"

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    key = headers_for(headers)
    first = await send(auth, "First question", key)
    assert first[-1]["event"] == "done"
    exchange = first[-1]["exchange"]
    assert exchange["tokens"] > 0
    assert (await send(auth, "First question", key))[-1]["exchange"] == exchange

    reused = await auth.client.post(URL, json={"text": "Different"}, headers=key)
    assert reused.status_code == 422
    assert not (await auth.client.get(URL, headers=other)).json()["items"]
    assert (await auth.client.get(URL)).status_code == 401

    await send(auth, "Second question", headers_for(headers))
    await send(auth, "Third question", headers_for(headers))
    assert len(seen) == 3
    assert isinstance(seen[1][0], ModelRequest)
    assert isinstance(seen[1][1], ModelResponse)
    assert "First question" in repr(seen[1])
    assert "Second question" in repr(seen[2])
    assert "First question" not in repr(seen[2])

    async with auth.peer("127.0.0.2") as device:
        page = (await device.get(URL, headers=headers, params={"size": 1})).json()
        assert page["items"][0]["prompt"] == "Third question"
        foreign = await device.get(
            URL, headers=other, params={"cursor": page["next_page"]}
        )
        assert foreign.status_code == 400
        assert (await device.delete(URL, headers=headers_for(other))).status_code == 204
        assert (
            await device.delete(URL, headers=headers_for(headers))
        ).status_code == 204

    await send(auth, "After clearing", headers_for(headers))
    assert len(seen[-1]) == 1
    assert not (await auth.client.get(URL, headers=other)).json()["items"]
    assert [
        row["prompt"]
        for row in (await auth.client.get(URL, headers=headers)).json()["items"]
    ] == ["After clearing"]


async def test_gateway_problems_are_terminal_and_history_keeps_successes(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    configure(auth, ai_daily_requests=2)
    _, unconsented = await login(auth)
    assert (await auth.client.get(URL, headers=unconsented)).json()[
        "provider_consent_required"
    ]
    no_consent = await send(auth, "Personal message", headers_for(unconsented))
    assert no_consent[-1]["problem"]["code"] == "ai-consent-required"
    _, headers = await ready(auth, email="ready@university.example")

    async def fail(_: list[ModelMessage], __: AgentInfo) -> AsyncIterator[str]:
        yield "Partial reply"
        raise ModelHTTPError(status_code=503, model_name="offline")

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=fail)
    )
    problem = await send(auth, "Try", headers_for({**headers, "Accept-Language": "ru"}))
    assert problem[-1]["problem"]["code"] == "ai-unavailable"
    assert problem[-1]["problem"]["title"] == "ИИ временно недоступен"

    monkeypatch.setattr(
        provider, "infer_model", lambda _: TestModel(custom_output_text="Answer")
    )
    assert (await send(auth, "Keep", headers_for(headers)))[-1]["event"] == "done"
    quota = await send(auth, "Over quota", headers_for(headers))
    assert quota[-1]["problem"]["code"] == "ai-quota-exceeded"
    assert len((await auth.client.get(URL, headers=headers)).json()["items"]) == 1

    settings = auth.app.state.settings
    with time_machine.travel(
        clock.now() + settings.assistant_history_retention, tick=False
    ):
        assert await purge_assistant_history(
            auth.app.state.session_factory, settings
        ) == {"exchanges": 1}
    assert (await auth.client.get(URL, headers=headers)).json()["items"] == []

    await auth.db.execute(update(AiPolicyRow).values(enabled=False))
    await auth.db.commit()
    hidden = await auth.client.get(URL, headers=unconsented)
    assert not hidden.json()["provider_consent_required"]
    disabled = await send(auth, "No provider call", headers_for(headers))
    assert disabled[-1]["problem"]["code"] == "ai-unavailable"
