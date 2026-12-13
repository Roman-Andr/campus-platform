"""Real assistant quote HTTP, scope, retry and model-envelope contracts."""

import json
from collections.abc import AsyncIterator
from typing import Any
from uuid import UUID

import pytest
from pydantic_ai.messages import ModelMessage, ModelRequest, UserPromptPart
from pydantic_ai.models.function import AgentInfo, FunctionModel
from sqlalchemy import select

from campus.core import clock
from campus.modules.ai import gateway
from campus.modules.ai.models import AssistantConversation, AssistantTurn
from tests.test_assistant import URL, allow_actions, headers_for
from tests.test_listings import auth, borrower, owner, places, publish
from tests.test_profile import Account

__all__ = ["auth", "borrower", "owner", "places"]

THREADS = "/api/v1/me/assistant/conversations"
TEMP = "/api/v1/me/assistant/temporary/messages"


async def _seed(account: Account, *, default: bool = False) -> tuple[str, UUID]:
    client = account.auth.client
    response = (
        await client.get(URL, headers=account.headers)
        if default
        else await client.post(THREADS, headers=headers_for(account.headers))
    )
    assert response.status_code in {200, 201}, response.text
    conversation = response.json()["conversation_id" if default else "id"]
    async with account.auth.app.state.session_factory.begin() as session:
        turn = AssistantTurn(
            user_id=UUID(account.tokens["user"]["id"]),
            conversation_id=UUID(conversation),
            prompt="Original question.",
            answer="Shared 🧪 visible text.\n\n[Read more](https://private.invalid/token)",
            tokens=8,
        )
        session.add(turn)
        await session.flush()
        turn_id = turn.id
    return conversation, turn_id


async def _locator(
    account: Account, conversation: str, turn: UUID
) -> dict[str, str | int]:
    response = await account.auth.client.get(
        f"{URL}/{turn}/quote-fragments",
        headers=account.headers,
        params={"conversation_id": conversation},
    )
    assert response.status_code == 200, response.text
    assert response.headers["Cache-Control"] == "private, no-store"
    payload = response.json()
    assert payload["version"] == "v1"
    first = payload["fragments"][0]
    assert first["text"] == "Shared 🧪 visible text."
    assert "https://private.invalid" not in response.text
    return {
        "version": "v1",
        "turn_id": str(turn),
        "ordinal": first["ordinal"],
        "start": 7,
        "end": len(first["text"]),
        "digest": first["digest"],
    }


async def test_quote_read_and_denied_send_do_not_create_or_contact_provider(
    borrower: Account, owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(gateway, "infer_model", lambda _: pytest.fail("No model call"))
    await allow_actions(borrower)
    conversation, turn = await _seed(borrower)
    client = borrower.auth.client
    path = f"{URL}/{turn}/quote-fragments"
    foreign = await client.get(
        path, headers=owner.headers, params={"conversation_id": conversation}
    )
    assert foreign.status_code == 404
    assert (await client.get(path, headers=borrower.headers)).status_code == 422
    locator = await _locator(borrower, conversation, turn)
    wrong_thread = await client.post(THREADS, headers=headers_for(borrower.headers))
    assert wrong_thread.status_code == 201
    body = {"text": "Consider this.", "quote": locator}
    denied = await client.post(
        URL,
        headers=headers_for(borrower.headers),
        params={"conversation_id": wrong_thread.json()["id"]},
        json=body,
    )
    assert denied.status_code == 404
    missing = await client.post(URL, headers=headers_for(borrower.headers), json=body)
    assert missing.status_code == 422
    assert (
        await borrower.auth.db.scalar(
            select(AssistantConversation.id).where(
                AssistantConversation.user_id == UUID(borrower.tokens["user"]["id"]),
                AssistantConversation.is_default,
            )
        )
    ) is None
    temporary = await client.post(
        TEMP, headers=headers_for(borrower.headers), json=body
    )
    assert temporary.status_code == 422


def _capture_provider(monkeypatch: pytest.MonkeyPatch) -> list[dict[str, Any]]:
    calls: list[dict[str, Any]] = []

    async def stream(messages: list[ModelMessage], _: AgentInfo) -> AsyncIterator[str]:
        request = messages[-1]
        assert isinstance(request, ModelRequest)
        prompt = request.parts[-1]
        assert isinstance(prompt, UserPromptPart)
        assert isinstance(prompt.content, str)
        calls.append(json.loads(prompt.content))
        yield "Synthetic response."

    monkeypatch.setattr(
        gateway, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    return calls


async def test_quote_card_document_is_bound_before_replay_and_expiry(
    borrower: Account, owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    await allow_actions(borrower)
    listing = await publish(owner, title="An authorized listing")
    conversation, turn = await _seed(borrower, default=True)
    quote = await _locator(borrower, conversation, turn)
    calls = _capture_provider(monkeypatch)
    client = borrower.auth.client
    params = {"conversation_id": conversation}
    key = headers_for(borrower.headers)
    body = {
        "text": "Summarize the sources.",
        "context": {"kind": "listing", "id": listing["id"]},
        "document_excerpt": "User-selected document.",
        "quote": quote,
    }
    sent = await client.post(URL, headers=key, params=params, json=body)
    assert sent.status_code == 200
    assert "event: done" in sent.text
    assert len(calls) == 1
    assert calls[0]["campus_user_request"] == body["text"]
    assert calls[0]["campus_document_excerpt"] == body["document_excerpt"]
    assert calls[0]["campus_quote_excerpt"] == "🧪 visible text."
    assert calls[0]["campus_context"]["target"] == body["context"]
    assert "https://private.invalid" not in json.dumps(calls)
    persisted = await borrower.auth.db.scalar(
        select(AssistantTurn).where(AssistantTurn.prompt == body["text"])
    )
    assert persisted is not None
    assert persisted.context_ref is not None
    assert set(persisted.context_ref) == {
        "kind",
        "id",
        "document_digest",
        "quote_v1_digest",
    }
    assert len(persisted.context_ref["quote_v1_digest"]) == 64
    assert "visible text" not in json.dumps(persisted.context_ref)
    same = await client.post(URL, headers=key, params=params, json=body)
    assert same.text == sent.text
    changed = await client.post(
        URL, headers=key, params=params, json={**body, "quote": {**quote, "start": 8}}
    )
    assert changed.status_code == 422
    assert changed.json()["code"] == "idempotency_key_reused"
    async with borrower.auth.app.state.session_factory.begin() as session:
        source = await session.get(AssistantTurn, turn)
        assert source is not None
        source.created_at = (
            clock.now() - borrower.auth.settings.assistant_history_retention
        )
    stale = await client.post(URL, headers=key, params=params, json=body)
    assert stale.status_code == 404
    assert len(calls) == 1


async def test_official_mode_excludes_both_attachments_and_replays_document_notice(
    borrower: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    await allow_actions(borrower)
    conversation, turn = await _seed(borrower)
    quote = await _locator(borrower, conversation, turn)
    calls = _capture_provider(monkeypatch)
    params = {"conversation_id": conversation}
    key = headers_for(borrower.headers | {"Accept-Language": "en"})
    document_excerpt = "Synthetic excluded document excerpt."
    body = {
        "text": "Справка: где деканат?",
        "quote": quote,
        "document_excerpt": document_excerpt,
    }
    sent = await borrower.auth.client.post(URL, headers=key, params=params, json=body)
    assert sent.status_code == 200
    assert calls
    assert calls == [{"campus_user_request": body["text"]}]
    replay = await borrower.auth.client.post(URL, headers=key, params=params, json=body)
    assert replay.text == sent.text
    done = [
        json.loads(line[6:])
        for line in sent.text.splitlines()
        if line.startswith("data: ")
    ][-1]
    assert done["event"] == "done"
    assert done["exchange"]["action_notices"] == [
        {
            "document_excluded": True,
            "text": (
                "In official reference mode, the selected excerpt "
                "was not sent to the model."
            ),
            "options": [],
        }
    ]
    assert document_excerpt not in sent.text
    assert "🧪 visible text." not in sent.text
    denied = await borrower.auth.client.post(
        URL,
        headers=key,
        params=params,
        json={**body, "quote": {**quote, "digest": "0" * 64}},
    )
    assert denied.status_code == 404
