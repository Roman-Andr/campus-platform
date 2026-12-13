"""Temporary assistant requests retain no content and share account quotas."""

import asyncio
import json
from collections.abc import AsyncIterator
from datetime import timedelta
from typing import Any
from unittest.mock import AsyncMock
from uuid import UUID, uuid4

import pytest
from pydantic_ai.messages import ModelMessage
from pydantic_ai.models.function import AgentInfo, FunctionModel
from redis.asyncio import Redis
from redis.exceptions import RedisError
from sqlalchemy import func, select

from campus.core.web import ProblemError
from campus.modules.ai import gateway as provider
from campus.modules.ai.models import AssistantConversation, AssistantTurn, DailyUsage
from campus.modules.ai.reference_grounding import uses_official_reference
from campus.modules.ai.temporary_retry import retry_admission, retry_bucket
from tests.test_ai_gateway import login, ready
from tests.test_assistant import URL, configure, headers_for, send
from tests.test_identity import Auth
from tests.test_identity import auth as auth  # noqa: PLC0414

OPTIONS = "/api/v1/me/assistant/temporary"
TEMPORARY = OPTIONS + "/messages"
CONVERSATIONS = "/api/v1/me/assistant/conversations"


async def reply(
    auth: Auth, headers: dict[str, str], body: dict[str, Any]
) -> list[dict[str, Any]]:
    response = await auth.client.post(TEMPORARY, headers=headers, json=body)
    assert response.status_code == 200, response.text
    assert response.headers["Cache-Control"] == "private, no-store"
    return [
        json.loads(line[6:])
        for line in response.text.splitlines()
        if line.startswith("data: ")
    ]


async def test_temporary_text_is_isolated_from_normal_history_and_not_stored(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    configure(auth)
    user, headers = await ready(auth)
    observations: list[tuple[set[str], str]] = []

    async def stream(
        messages: list[ModelMessage], info: AgentInfo
    ) -> AsyncIterator[str]:
        observations.append(
            ({tool.name for tool in info.function_tools}, repr(messages))
        )
        yield "Private reply."

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    options = await auth.client.get(OPTIONS, headers=headers)
    assert options.status_code == 200
    assert options.json()["provider_consent_required"] is False
    assert (
        await auth.db.scalar(select(func.count()).select_from(AssistantConversation))
        == 0
    )

    saved = await send(auth, "SavedGreenMarker", headers_for(headers))
    assert saved[-1]["event"] == "done"
    key = headers_for(headers)
    prompt = "Campus reference: TemporaryBlueMarker"
    assert uses_official_reference(prompt)
    body = {
        "text": prompt,
        "history": [{"prompt": "PreviousBlueMarker", "answer": "Previous result"}],
    }
    frames = await reply(auth, key, body)
    assert frames[-1]["event"] == "done"
    assert frames[-1]["exchange"]["actions"] == []
    assert frames[-1]["exchange"]["photo_ids"] == []
    assert frames[-1]["exchange"]["action_notices"] == []
    (initial, temporary) = observations
    assert initial[0]
    assert temporary[0] == set()
    assert "PreviousBlueMarker" in temporary[1]
    assert "SavedGreenMarker" not in temporary[1]

    unexpected = await auth.client.post(
        TEMPORARY,
        headers=headers_for(headers),
        json={"text": "Do not forward", "photo_ids": []},
    )
    assert unexpected.status_code == 422
    duplicate = await auth.client.post(TEMPORARY, headers=key, json=body)
    assert duplicate.status_code == 422
    assert duplicate.json()["code"] == "idempotency_key_reused"
    assert len(observations) == 2
    stored = await auth.db.scalars(
        select(AssistantTurn.prompt).where(AssistantTurn.user_id == user)
    )
    assert stored.all() == ["SavedGreenMarker"]
    history = await auth.client.get(URL, headers=headers)
    assert [entry["prompt"] for entry in history.json()["items"]] == [
        "SavedGreenMarker"
    ]
    search = await auth.client.get(
        CONVERSATIONS, headers=headers, params={"q": "TemporaryBlueMarker"}
    )
    assert search.json()["items"] == []
    settings = auth.app.state.settings
    redis_key = retry_bucket(settings, user)
    (digest,) = await auth.redis.zrange(redis_key, 0, -1)
    assert len(digest) == 64
    assert key["Idempotency-Key"].encode() not in digest
    assert str(user) not in redis_key
    assert 0 < await auth.redis.pttl(redis_key) <= 600_000


async def test_temporary_chat_uses_account_consent_and_shared_quota(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    configure(auth, ai_daily_requests=1)
    denied_user, unauthorized = await login(
        auth, email="temp-ineligible@university.example"
    )
    options = await auth.client.get(OPTIONS, headers=unauthorized)
    assert options.json()["provider_consent_required"] is True
    settings = auth.app.state.settings
    for question in ("First private question", "Next private question"):
        refused = await reply(auth, headers_for(unauthorized), {"text": question})
        assert refused[-1]["problem"]["code"] == "ai-consent-required"
    assert await auth.redis.exists(retry_bucket(settings, denied_user)) == 0
    user, headers = await ready(auth)
    calls = 0

    async def stream(_: list[ModelMessage], info: AgentInfo) -> AsyncIterator[str]:
        nonlocal calls
        calls += 1
        assert info.function_tools == []
        yield "A reply."

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    first_key = headers_for(headers)
    body = {"text": "Temporary"}
    assert (await reply(auth, first_key, body))[-1]["event"] == "done"
    for question in ("One more question", "Another private question"):
        refused = await reply(auth, headers_for(headers), {"text": question})
        assert refused[-1]["problem"]["code"] == "ai-quota-exceeded"
    assert await auth.redis.zcard(retry_bucket(settings, user)) == 1
    duplicate = await auth.client.post(TEMPORARY, headers=first_key, json=body)
    assert duplicate.status_code == 422
    assert duplicate.json()["code"] == "idempotency_key_reused"
    normal = await send(auth, "Saved", headers_for(headers))
    assert normal[-1]["problem"]["code"] == "ai-quota-exceeded"
    assert calls == 1


@pytest.mark.parametrize("mode", ["failed", "aborted"])
async def test_temporary_stream_releases_quota_reservation_on_exit(
    auth: Auth, monkeypatch: pytest.MonkeyPatch, mode: str
) -> None:
    configure(auth)
    user, headers = await ready(auth)
    started = asyncio.Event()

    async def stream(_: list[ModelMessage], _info: AgentInfo) -> AsyncIterator[str]:
        started.set()
        if mode == "failed":
            raise RuntimeError("FunctionModel failed")
        yield "Part"
        await asyncio.Event().wait()

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    request = asyncio.create_task(
        reply(auth, headers_for(headers), {"text": "Question"})
    )
    if mode == "aborted":
        try:
            await asyncio.wait_for(started.wait(), timeout=90)
        finally:
            request.cancel()
            with pytest.raises(asyncio.CancelledError):
                await request
    else:
        frames = await request
        assert frames[-1]["event"] == "error"
    usage = await auth.db.scalar(select(DailyUsage).where(DailyUsage.user_id == user))
    assert usage is not None
    assert usage.reserved_tokens == 0
    assert await auth.db.scalar(select(func.count()).select_from(AssistantTurn)) == 0


async def test_authorized_temporary_admissions_are_atomically_capped(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    configure(auth, assistant_temporary_retry_limit=2)
    user, headers = await ready(auth)
    calls = 0

    async def stream(_: list[ModelMessage], _info: AgentInfo) -> AsyncIterator[str]:
        nonlocal calls
        calls += 1
        yield "Synthetic response."

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    settings = auth.app.state.settings
    bucket = retry_bucket(settings, user)
    # Redis keeps each member's own expiry. A stale fixture stops counting.
    await auth.redis.zadd(bucket, {"stale-fixture": 1})
    responses = await asyncio.gather(
        *(
            auth.client.post(
                TEMPORARY,
                headers=headers_for(headers),
                json={"text": question},
            )
            for question in ("First question", "Second question", "Third question")
        )
    )
    assert sorted(result.status_code for result in responses) == [200, 200, 429]
    assert all("event: done" in r.text for r in responses if r.status_code == 200)
    capped = next(r for r in responses if r.status_code == 429)
    assert int(capped.headers["Retry-After"]) > 0
    assert calls == 2
    assert await auth.redis.zcard(bucket) == 2
    assert await auth.redis.zscore(bucket, "stale-fixture") is None
    ttl = await auth.redis.pttl(bucket)
    assert 0 < ttl <= 600_000
    rejected = await auth.client.post(
        TEMPORARY, headers=headers_for(headers), json={"text": "Next question"}
    )
    assert rejected.status_code == 429
    assert 0 < await auth.redis.pttl(bucket) <= ttl


async def test_temporary_retry_expires_and_fails_closed(auth: Auth) -> None:
    settings = auth.app.state.settings.model_copy(
        update={"assistant_temporary_retry_ttl": timedelta(milliseconds=150)}
    )
    user, key = uuid4(), uuid4()
    bucket = retry_bucket(settings, user)
    assert await retry_admission(auth.redis, settings, user, key, reserve=True) == 1
    assert 0 < await auth.redis.pttl(bucket) <= 150
    await asyncio.sleep(0.2)
    assert await auth.redis.exists(bucket) == 0
    assert await retry_admission(auth.redis, settings, user, key, reserve=True) == 1

    unavailable = AsyncMock(spec=Redis)
    unavailable.eval.side_effect = RedisError("unavailable")
    with pytest.raises(ProblemError) as failure:
        await retry_admission(unavailable, settings, user, UUID(int=0), reserve=True)
    assert failure.value.problem_type.code == "ai-unavailable"
