"""Private dialogue persistence, streaming and gateway failures."""

import asyncio
import json
from collections.abc import AsyncIterator
from typing import Any
from uuid import UUID, uuid4

import pytest
import time_machine
from fastapi import FastAPI
from pydantic_ai.exceptions import ModelHTTPError
from pydantic_ai.messages import (
    ModelMessage,
    ModelRequest,
    ModelResponse,
    ToolReturnPart,
    UserPromptPart,
)
from pydantic_ai.models.function import (
    AgentInfo,
    DeltaToolCall,
    DeltaToolCalls,
    FunctionModel,
)
from pydantic_ai.models.test import TestModel
from sqlalchemy import update
from starlette.types import Message

from campus.core import clock
from campus.modules.ai import gateway as provider
from campus.modules.ai.assistant import purge_assistant_history
from campus.modules.ai.models import AiPolicyRow
from campus.modules.ai.read_tools import read_catalog
from campus.modules.identity import Role, RoleAssignment
from tests.affiliation_helpers import confirm_areas
from tests.test_ai_gateway import AI_CONSENT, CROSS_BORDER, consent, login, ready
from tests.test_ai_gateway import offline as offline  # noqa: PLC0414
from tests.test_identity import Auth
from tests.test_identity import auth as auth  # noqa: PLC0414
from tests.test_listings import borrower as borrower  # noqa: PLC0414
from tests.test_listings import owner as owner  # noqa: PLC0414
from tests.test_listings import publish, request, reserve
from tests.test_profile import Account, Places, moscow_profile
from tests.test_profile import places as places  # noqa: PLC0414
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
        provider,
        "infer_model",
        lambda _: TestModel(call_tools=[], custom_output_text="Answer"),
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


# Resolve each tool parameter against the same generated OpenAPI operation.
def test_read_catalog_matches_openapi(client: Any) -> None:
    app: FastAPI = client.app
    document = app.openapi()
    operations = {
        "listing_feed": "/listings",
        "get_listing": "/listings/{listing_id}",
        "get_public_profile": "/users/{user_id}",
        "my_listings": "/listings/mine",
        "my_reservations": "/listings/reservations/mine",
        "my_waitlist": "/listings/waitlist/mine",
    }
    catalog = read_catalog(document)
    assert catalog.keys() == operations.keys()

    def resolve(schema: Any) -> Any:
        if isinstance(schema, list):
            return [resolve(item) for item in schema]
        if not isinstance(schema, dict):
            return schema
        return {
            **document["components"]["schemas"].get(
                schema.get("$ref", "").split("/")[-1], {}
            ),
            **{key: resolve(item) for key, item in schema.items() if key != "$ref"},
        }

    for name, suffix in operations.items():
        path = "/api/v1" + suffix
        get = document["paths"][path]["get"]
        assert get["operationId"] == name
        tool = catalog[name]
        assert tool.path == path
        assert tool.description == (get.get("description") or get["summary"])
        parameters = [
            param for param in get["parameters"] if param["in"] in ("path", "query")
        ]
        assert set(tool.schema["properties"]) == {param["name"] for param in parameters}
        assert tool.schema["required"] == [
            param["name"] for param in parameters if param["required"]
        ]
        assert tool.schema["additionalProperties"] is False
        for param in parameters:
            expected = resolve(param["schema"])
            if "description" in param:
                expected["description"] = param["description"]
            assert tool.schema["properties"][param["name"]] == expected


def _calls(*specs: tuple[str, dict[str, Any]]) -> DeltaToolCalls:
    return {
        i: DeltaToolCall(
            name=name, json_args=json.dumps(arguments), tool_call_id=f"call_{i}"
        )
        for i, (name, arguments) in enumerate(specs)
    }


def _returns(messages: list[ModelMessage]) -> list[dict[str, Any]]:
    last = messages[-1]
    assert isinstance(last, ModelRequest)
    returned = []
    for part in last.parts:
        if isinstance(part, ToolReturnPart):
            assert isinstance(part.content, str)
            returned.append(json.loads(part.content))
    return returned


@pytest.mark.parametrize("role", [None, Role.MODERATOR, Role.ADMINISTRATOR])
async def test_assistant_reads_as_member(  # noqa: PLR0913, PLR0915 - role matrix fixtures and assertions
    *,
    auth: Auth,
    owner: Account,
    borrower: Account,
    role: Role | None,
    places: Places,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    configure(auth, assistant_read_calls=8, ai_embedding_model="offline-embeddings")
    await confirm_areas(owner)
    hidden = await publish(
        owner, title="Private dormitory fixture", visibility="dormitory"
    )
    public = await publish(
        owner,
        title="Campus bicycle fixture",
        description='Contact owner@example.org. "Hello".',
    )
    third = Account(auth, await auth.login(email="third@university.example"))
    assert (await third.put(moscow_profile(places))).status_code == 200
    assert (await reserve(owner, await publish(third))).status_code == 201
    own_reservation = await publish(third)
    assert (await reserve(borrower, own_reservation)).status_code == 201
    await publish(borrower)
    privacy = await auth.client.put(
        "/api/v1/me/area-privacy",
        json={"policy": "related"},
        headers=headers_for(owner.headers),
    )
    assert privacy.status_code == 200, privacy.text
    target = owner.tokens["user"]["id"]
    caller = UUID(borrower.tokens["user"]["id"])
    if role:
        auth.db.add(RoleAssignment(user_id=caller, role=role))
        await auth.db.commit()
    assert (
        await auth.client.get(f"/api/v1/users/{target}", headers=borrower.headers)
    ).json()["details"] is None
    if role is Role.ADMINISTRATOR:
        assert (await request(borrower, "GET", f"/{hidden['id']}")).status_code == 200
    await consent(auth, borrower.headers, CROSS_BORDER)
    await consent(auth, borrower.headers, AI_CONSENT)

    seen = []

    async def stream(
        messages: list[ModelMessage], info: AgentInfo
    ) -> AsyncIterator[str | DeltaToolCalls]:
        returned = _returns(messages)
        if not returned:
            assert {tool.name for tool in info.function_tools} == {
                "listing_feed",
                "get_listing",
                "get_public_profile",
                "my_listings",
                "my_reservations",
                "my_waitlist",
            }
            yield _calls(
                ("listing_feed", {"q": "bicycle fixture", "size": 1}),
                ("get_listing", {"listing_id": public["id"]}),
                ("get_listing", {"listing_id": hidden["id"]}),
                ("get_public_profile", {"user_id": target}),
                ("my_listings", {}),
                ("my_reservations", {}),
                ("my_waitlist", {}),
                ("listing_feed", {"area": "dormitory"}),
            )
        else:
            seen.extend(returned)
            yield "Found a bicycle."

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    headers = headers_for({**borrower.headers, "Accept-Language": "en"})
    frames = await send(auth, "Find a bicycle", headers)
    assert frames[-1]["event"] == "done", frames
    assert len(seen) == 8
    assert seen[0]["campus_api_data"]["items"][0]["id"] == public["id"]
    detail = seen[1]["campus_api_data"]
    assert detail["id"] == public["id"]
    assert "owner@example.org" not in detail["description"]
    assert '"Hello"' in detail["description"]
    assert detail["author_name"].startswith("[P")
    assert seen[2] == {"campus_api_error": "read_unavailable"}
    assert seen[3]["campus_api_data"]["details"] is None
    assert seen[4]["campus_api_data"]["items"]
    assert [item["listing_id"] for item in seen[5]["campus_api_data"]["items"]] == [
        own_reservation["id"]
    ]
    assert seen[6]["campus_api_data"]["items"] == []
    assert seen[7]["campus_api_data"]["items"] == []
    exchange = frames[-1]["exchange"]
    assert exchange["read_calls"] == [
        frame["function"] for frame in frames if frame["event"] == "read_call"
    ]
    assert len(exchange["read_calls"]) == 8
    assert exchange["listing_ids"] == [
        frame["listing_id"] for frame in frames if frame["event"] == "listing"
    ]
    assert exchange["listing_ids"].count(public["id"]) == 1
    assert (await send(auth, "Find a bicycle", headers))[-1]["exchange"] == exchange
    russian = (
        await auth.client.get(
            URL, headers={**borrower.headers, "Accept-Language": "ru"}
        )
    ).json()["items"][0]
    assert russian["read_calls"][0] == "Поиск и просмотр объявлений"
    assert russian["listing_ids"] == exchange["listing_ids"]


async def test_reads_are_bounded_and_limit_finishes_normally(
    auth: Auth, owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    configure(auth, assistant_read_calls=2, assistant_read_result_bytes=128)
    headers = owner.headers
    await consent(auth, headers, CROSS_BORDER)
    await consent(auth, headers, AI_CONSENT)
    listing = await publish(owner, description="A" * 300)
    rounds = 0

    async def stream(
        messages: list[ModelMessage], _: AgentInfo
    ) -> AsyncIterator[str | DeltaToolCalls]:
        nonlocal rounds
        rounds += 1
        if rounds == 1:
            yield _calls(
                ("my_reservations", {"user_id": str(uuid4())}),
                ("get_listing", {"listing_id": listing["id"]}),
            )
        else:
            assert _returns(messages) == [
                {"campus_api_error": "invalid_arguments"},
                {"campus_api_error": "result_too_large"},
            ]
            yield _calls(("my_listings", {}))

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    frames = await send(
        auth, "Find everything", headers_for({**headers, "Accept-Language": "en"})
    )
    assert [event["event"] for event in frames] == [
        "read_call",
        "read_call",
        "delta",
        "done",
    ]
    assert "reached the limit" in frames[-1]["exchange"]["answer"]
    assert rounds == 2


@pytest.mark.parametrize(
    "operation", ["list_messages", "list_chat_members", "listing_interactions"]
)
async def test_unlisted_tool_cannot_read(
    auth: Auth, monkeypatch: pytest.MonkeyPatch, operation: str
) -> None:
    configure(auth)
    _, headers = await ready(auth)
    rounds = 0

    async def stream(
        _: list[ModelMessage], info: AgentInfo
    ) -> AsyncIterator[str | DeltaToolCalls]:
        nonlocal rounds
        rounds += 1
        assert operation not in {tool.name for tool in info.function_tools}
        yield _calls((operation, {}))

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    frames = await send(auth, "Read private data", headers_for(headers))
    assert [frame["event"] for frame in frames] == ["error"]
    assert rounds == 1
