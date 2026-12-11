"""The gateway's provider boundary, consents, and transactional quotas."""

import asyncio
from collections.abc import Sequence
from datetime import date, timedelta
from typing import Any
from unittest.mock import AsyncMock
from uuid import UUID, uuid4

import httpx2
import pytest
import structlog
import time_machine
from openai import APIStatusError, APITimeoutError
from pydantic_ai import models
from pydantic_ai.embeddings import TestEmbeddingModel
from pydantic_ai.embeddings.result import EmbeddingResult, EmbedInputType
from pydantic_ai.embeddings.settings import EmbeddingSettings
from pydantic_ai.exceptions import AgentRunError, ModelHTTPError
from pydantic_ai.messages import (
    ModelMessage,
    ModelRequest,
    ModelResponse,
    TextPart,
    UserPromptPart,
)
from pydantic_ai.models.function import AgentInfo, FunctionModel
from pydantic_ai.models.test import TestModel
from pydantic_ai.usage import RequestUsage
from sqlalchemy import select
from structlog.testing import capture_logs

from campus.core.config import Settings
from campus.core.outbox import OutboxMessage
from campus.core.web import ProblemError
from campus.modules.ai import AiGateway
from campus.modules.ai import gateway as provider
from campus.modules.ai.models import DailyUsage, MonthlyUsage
from campus.modules.ai.privacy import Pseudonyms
from campus.modules.identity import DocumentKind, Role, RoleAssignment, publish_document
from tests.test_identity import Auth
from tests.test_identity import auth as auth  # noqa: PLC0414 - pytest fixture
from tests.test_metrics import value
from tests.test_moderation_admin import assert_problem, audit_records, call, sign_in
from tests.test_profile import Account, Places, moscow_profile
from tests.test_profile import places as places  # noqa: PLC0414 - pytest fixture

USAGE = "/api/v1/me/ai/usage"
AI_CONSENT = "/api/v1/me/consents/ai-provider"
CROSS_BORDER = "/api/v1/me/consents/cross-border"
PROMPT = "x" * 12


def build(auth: Auth, **overrides: Any) -> AiGateway:
    settings = Settings(
        **{
            **auth.settings.model_dump(),
            "ai_model": "anthropic:offline-test",
            "ai_embedding_model": "openai:offline-test",
            "ai_prompt_overhead_tokens": 1,
            "ai_max_output_tokens": 10,
            "ai_embedding_timeout": 2,
            **overrides,
        }
    )
    return AiGateway(auth.app.state.session_factory, settings)


@pytest.fixture(autouse=True)
def offline(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(models, "ALLOW_MODEL_REQUESTS", False)
    # The app reconfigures logging for each test. Capture from a fresh logger.
    monkeypatch.setattr(provider, "logger", structlog.get_logger(provider.__name__))
    monkeypatch.setattr(
        provider, "infer_model", lambda _: TestModel(custom_output_text="ok")
    )
    monkeypatch.setattr(
        provider,
        "infer_embedding_model",
        lambda *_args, **_kwargs: TestEmbeddingModel(),
    )


async def login(auth: Auth, **overrides: Any) -> tuple[UUID, dict[str, str]]:
    tokens = await auth.login(**overrides)
    return UUID(tokens["user"]["id"]), {
        "Authorization": f"Bearer {tokens['access_token']}"
    }


async def consent(
    auth: Auth, headers: dict[str, str], path: str, *, accepted: bool = True
) -> None:
    documents = (await auth.client.get("/api/v1/documents")).json()
    kind = DocumentKind.AI_PROVIDER if path == AI_CONSENT else DocumentKind.CROSS_BORDER
    document = next(document for document in documents if document["kind"] == kind)
    assert document["required"] is False
    response = await auth.client.put(
        path,
        json={"document_id": document["id"], "accepted": accepted},
        headers={**headers, "Idempotency-Key": str(uuid4())},
    )
    assert response.status_code == 204, response.text


async def ready(auth: Auth, **overrides: Any) -> tuple[UUID, dict[str, str]]:
    user, headers = await login(auth, **overrides)
    await consent(auth, headers, CROSS_BORDER)
    await consent(auth, headers, AI_CONSENT)
    return user, headers


def problem(error: pytest.ExceptionInfo[ProblemError], code: str, status: int) -> None:
    assert error.value.problem_type.code == code
    assert error.value.problem_type.status == status


def _prompt(messages: list[ModelMessage]) -> str:
    request = messages[-1]
    assert isinstance(request, ModelRequest)
    part = request.parts[-1]
    assert isinstance(part, UserPromptPart)
    assert isinstance(part.content, str)
    return part.content


def output(tokens: int, text: str = "ok") -> ModelResponse:
    return ModelResponse([TextPart(text)], usage=RequestUsage(input_tokens=tokens))


def test_pseudonyms_preserve_links_punctuation_and_literal_labels() -> None:
    link = (
        "https://campus.example/users/019ab1f9-9aa2-7050-b9a5-5db651f774f9/reviews?q=2"
    )
    original = f"[P1] Алиса, Алиса: {link}. t.me/alisatest, +375 (29) 123-45-67!"
    pseudonyms = Pseudonyms(["Алиса"], [original])
    masked = pseudonyms.mask(original)
    assert masked == "[P1] [P2], [P2]: [L1]. [T1], [H1]!"
    assert pseudonyms.restore(masked + " [E99]") == original + " [E99]"


async def test_gateway_masks_known_users_and_contacts_before_provider_call(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    user, headers = await ready(auth)
    other, _ = await login(
        auth, email="sasha@university.example", first_name="Саша", last_name="Ким"
    )
    original = (
        f"Иван O'Neil, Саша Ким: sasha@university.example, @sasha, "
        f"+375 (29) 123-45-67, https://campus.example/users/{other}."
    )

    def echo(messages: list[ModelMessage], info: AgentInfo) -> ModelResponse:
        assert info.model_settings is not None
        assert info.model_settings["max_tokens"] == 10
        prompt = _prompt(messages)
        assert prompt == "[P1], [P2]: [E1], [T1], [H1], [L1]."
        request = messages[-1]
        assert isinstance(request, ModelRequest)
        assert request.instructions == "Summarize the note by [P3]."
        return output(5, prompt)

    def choose_model(name: str) -> FunctionModel:
        assert name == "anthropic:offline-test"
        return FunctionModel(echo)

    monkeypatch.setattr(provider, "infer_model", choose_model)
    gateway = build(auth)
    assert (
        await gateway.generate_text(
            user, original, instructions="Summarize the note by Иван."
        )
        == original
    )
    usage = await auth.client.get(USAGE, headers=headers)
    assert usage.status_code == 200
    assert usage.headers["Cache-Control"] == "private, no-store"
    assert usage.json()["daily_requests_remaining"] == 29
    assert usage.json()["daily_tokens_remaining"] == 49_995
    assert (await auth.client.get(USAGE)).status_code == 401


async def test_requires_current_separate_consent_and_honors_both_revocations(
    auth: Auth,
) -> None:
    user, headers = await login(auth)
    disabled = build(auth, ai_model="", ai_embedding_model="")
    with pytest.raises(ProblemError) as error:
        await disabled.generate_text(user, "hello")
    problem(error, "ai-unavailable", 503)
    with pytest.raises(ProblemError) as error:
        await disabled.embed(user, "hello", input_type="query")
    problem(error, "ai-unavailable", 503)

    gateway = build(auth)
    for missing in (AI_CONSENT, CROSS_BORDER):
        await consent(auth, headers, missing, accepted=False)
        with pytest.raises(ProblemError) as error:
            await gateway.generate_text(user, "hello")
        problem(error, "ai-consent-required", 403)
        await consent(auth, headers, missing)
    assert await gateway.generate_text(user, "hello") == "ok"
    await consent(auth, headers, AI_CONSENT, accepted=False)
    with pytest.raises(ProblemError) as error:
        await gateway.embed(user, "hello", input_type="query")
    problem(error, "ai-consent-required", 403)
    await consent(auth, headers, AI_CONSENT)
    await consent(auth, headers, CROSS_BORDER, accepted=False)
    with pytest.raises(ProblemError) as error:
        await gateway.generate_text(user, "hello")
    problem(error, "ai-consent-required", 403)

    await consent(auth, headers, CROSS_BORDER)
    await publish_document(
        auth.db, DocumentKind.AI_PROVIDER, text_en="New", text_ru="Новое"
    )
    await auth.db.commit()
    with pytest.raises(ProblemError) as error:
        await gateway.generate_text(user, "hello")
    problem(error, "ai-consent-required", 403)
    assert (await auth.client.get(USAGE, headers=headers)).json()[
        "daily_requests_remaining"
    ] == 29


@pytest.mark.parametrize("limit", ["requests", "tokens"])
async def test_daily_quota_reserves_in_flight_and_rolls_over_in_city(
    auth: Auth, places: Places, monkeypatch: pytest.MonkeyPatch, limit: str
) -> None:
    # Configure a city that differs from the default Moscow fallback.
    tokens = await auth.login()
    account = Account(auth, tokens)
    profile = moscow_profile(
        places,
        city_id=str(places.perm),
        faculty_id=str(places.perm_faculty),
        dormitory_id=None,
    )
    assert (await account.put(profile)).status_code == 200
    user = UUID(tokens["user"]["id"])
    headers = {"Authorization": f"Bearer {tokens['access_token']}"}
    await consent(auth, headers, CROSS_BORDER)
    await consent(auth, headers, AI_CONSENT)

    entered, release = asyncio.Event(), asyncio.Event()

    async def held(_messages: list[ModelMessage], _info: AgentInfo) -> ModelResponse:
        entered.set()
        await release.wait()
        return output(20)

    monkeypatch.setattr(provider, "infer_model", lambda _: FunctionModel(held))
    gateway = build(
        auth,
        ai_daily_requests=1 if limit == "requests" else 30,
        ai_daily_tokens=20 if limit == "tokens" else 50_000,
    )
    with time_machine.travel("2026-12-15T18:59:59+00:00", tick=False) as clock:
        task = asyncio.create_task(gateway.generate_text(user, PROMPT))
        try:
            await asyncio.wait_for(entered.wait(), timeout=5)
            with pytest.raises(ProblemError) as error:
                await gateway.generate_text(user, PROMPT)
            problem(error, "ai-quota-exceeded", 429)
        finally:
            release.set()
            assert await task == "ok"
        with pytest.raises(ProblemError) as error:
            await gateway.generate_text(user, PROMPT)
        problem(error, "ai-quota-exceeded", 429)
        clock.shift(timedelta(seconds=1))
        assert await gateway.generate_text(user, PROMPT) == "ok"
    rows = (await auth.db.scalars(select(DailyUsage).order_by(DailyUsage.day))).all()
    assert [
        (row.day, row.requests, row.tokens, row.reserved_tokens) for row in rows
    ] == [(date(2026, 12, 15), 1, 20, 0), (date(2026, 12, 16), 1, 20, 0)]


async def test_combined_monthly_quota_reserve_and_admin_warning(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    user, _ = await ready(auth)
    admin, _ = await login(auth, email="admin@staff.example")
    auth.db.add(RoleAssignment(user_id=admin, role=Role.ADMINISTRATOR))
    await auth.db.commit()

    class RecordingEmbedder(TestEmbeddingModel):
        async def embed(
            self,
            inputs: str | Sequence[str],
            *,
            input_type: EmbedInputType,
            settings: EmbeddingSettings | None = None,
        ) -> EmbeddingResult:
            assert inputs == "[E1] " + PROMPT
            assert input_type in {"query", "document"}
            result = await super().embed(
                inputs, input_type=input_type, settings=settings
            )
            result.usage.input_tokens = 20
            return result

    def choose_embedding(name: str, **_kwargs: Any) -> RecordingEmbedder:
        assert name == "openai:offline-test"
        return RecordingEmbedder()

    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(lambda _m, _i: output(20))
    )
    monkeypatch.setattr(provider, "infer_embedding_model", choose_embedding)
    gateway = build(auth, ai_monthly_tokens=60, ai_embedding_reserve_tokens=40)
    with time_machine.travel("2026-12-31T23:59:59+00:00", tick=False) as clock:
        assert await gateway.generate_text(user, PROMPT) == "ok"
        with pytest.raises(ProblemError) as error:
            await gateway.generate_text(user, PROMPT)
        problem(error, "ai-quota-exceeded", 429)
        # The masked input fits the reserve, and each call reports 20 tokens.
        embed_prompt = "email@example.org " + PROMPT
        first, second = await asyncio.gather(
            gateway.embed(user, embed_prompt, input_type="query"),
            gateway.embed(user, embed_prompt, input_type="document"),
        )
        assert first == second
        assert first.model == "openai:offline-test"
        assert first.vector == [1.0] * 8
        with pytest.raises(ProblemError) as error:
            await gateway.embed(user, embed_prompt, input_type="query")
        problem(error, "ai-quota-exceeded", 429)
        clock.shift(timedelta(seconds=1))
        assert await gateway.generate_text(user, PROMPT) == "ok"
    rows = (
        await auth.db.scalars(select(MonthlyUsage).order_by(MonthlyUsage.month))
    ).all()
    assert [
        (row.month, row.chat_tokens, row.embedding_tokens, row.alerted) for row in rows
    ] == [(date(2026, 12, 1), 20, 40, True), (date(2027, 1, 1), 20, 0, False)]
    warnings = (
        await auth.db.scalars(
            select(OutboxMessage).where(
                OutboxMessage.payload["type"].as_string() == "ai.quota_warning"
            )
        )
    ).all()
    assert len(warnings) == 1
    assert warnings[0].payload["recipients"] == [str(admin)]
    assert "80%" in warnings[0].payload["text"]["en"]
    assert "80%" in warnings[0].payload["text"]["ru"]


@pytest.mark.parametrize("failure", ["rate_limit", "unavailable", "timeout", "agent"])
async def test_provider_failure_is_local_to_ai(
    auth: Auth, monkeypatch: pytest.MonkeyPatch, failure: str
) -> None:
    user, headers = await ready(auth)
    status = {"rate_limit": 429, "unavailable": 503}.get(failure)
    reason = (
        "http" if status is not None else ("other" if failure == "agent" else failure)
    )
    exception_class = {
        "http": "ModelHTTPError",
        "timeout": "TimeoutError",
        "other": "AgentRunError",
    }[reason]

    async def fail(_messages: list[ModelMessage], _info: AgentInfo) -> ModelResponse:
        if status is not None:
            raise ModelHTTPError(status, "offline-test", body="Private provider reply")
        if failure == "agent":
            raise AgentRunError("Private agent diagnostics")
        await asyncio.sleep(1)
        pytest.fail("Provider should have timed out")

    monkeypatch.setattr(provider, "infer_model", lambda _: FunctionModel(fail))
    metrics = auth.app.state.metrics
    before = await metrics.render()
    with capture_logs() as logs, pytest.raises(ProblemError) as error:
        await build(auth, ai_timeout=0.05).generate_text(user, "Private prompt")
    problem(error, "ai-unavailable", 503)
    assert error.value.__suppress_context__
    [event] = [event for event in logs if event["event"] == "ai_provider_failed"]
    assert event.pop("duration_seconds") >= 0
    assert event == {
        "event": "ai_provider_failed",
        "log_level": "warning",
        "reason": reason,
        "exception_class": exception_class,
        "provider_status": status,
        "model": "anthropic:offline-test",
        "call_kind": "text",
    }
    after = await metrics.render()
    for label in ("http", "timeout", "other"):
        metric = "campus_ai_provider_errors_total"
        assert value(after, metric, reason=label) == value(
            before, metric, reason=label
        ) + (label == reason)
    assert (await auth.client.get("/api/v1/health")).status_code == 200
    usage = (await auth.client.get(USAGE, headers=headers)).json()
    assert usage["daily_requests_remaining"] == 29


@pytest.mark.parametrize(("status", "reason"), [(502, "http"), (None, "timeout")])
async def test_embedding_sdk_failure_logs_safe_metadata(
    auth: Auth, monkeypatch: pytest.MonkeyPatch, status: int | None, reason: str
) -> None:
    user, _ = await ready(auth)
    request = httpx2.Request(
        "POST",
        "https://provider.invalid/embeddings",
        headers={"Authorization": "Bearer synthetic-credential"},
        content="Private embedding input",
    )
    failure = (
        APIStatusError(
            "Private reply",
            response=httpx2.Response(status, request=request),
            body="Private response body",
        )
        if status is not None
        else APITimeoutError(request)
    )
    monkeypatch.setattr(provider, "_embed", AsyncMock(side_effect=failure))
    with capture_logs() as logs, pytest.raises(ProblemError) as error:
        await build(auth).embed(user, "Private embedding input", input_type="query")
    problem(error, "ai-unavailable", 503)
    [event] = [event for event in logs if event["event"] == "ai_provider_failed"]
    assert event.pop("duration_seconds") >= 0
    assert event == {
        "event": "ai_provider_failed",
        "log_level": "warning",
        "reason": reason,
        "exception_class": type(failure).__name__,
        "provider_status": status,
        "model": "openai:offline-test",
        "call_kind": "embedding",
    }


ADMIN_SETTINGS = "/admin/ai/settings"
POLICY = {
    "enabled": True,
    "daily_requests": 10,
    "daily_tokens": 100,
    "monthly_tokens": 60,
    "embedding_reserve": 20,
}


@pytest.mark.parametrize(
    ("role", "account_type", "status"),
    [
        (Role.ADMINISTRATOR, "employee", 200),
        (Role.MODERATOR, "employee", 403),
        (Role.HEADMAN, "student", 403),
        (None, "student", 403),
        (None, "employee", 403),
        (None, "alumni", 403),
        (None, "former_employee", 403),
        (None, None, 401),
    ],
)
async def test_ai_settings_role_matrix(
    auth: Auth, places: Places, role: Role | None, account_type: str | None, status: int
) -> None:
    admin = (
        await sign_in(
            auth,
            "role@university.example",
            role=role,
            account_type=account_type,
            places=places,
        )
        if account_type is not None
        else Account(auth, {"access_token": "invalid"})
    )
    get = await call(admin, "GET", ADMIN_SETTINGS)
    assert get.status_code == status, get.text
    put = await call(admin, "PUT", f"{ADMIN_SETTINGS}?version=0", POLICY)
    assert put.status_code == (204 if status == 200 else status), put.text


async def test_ai_settings_validation_replay_and_concurrent_writes(auth: Auth) -> None:
    admin = await sign_in(auth, "admin@staff.example", role=Role.ADMINISTRATOR)
    path = f"{ADMIN_SETTINGS}?version=0"
    for invalid in (
        {**POLICY, "daily_requests": 0},
        {**POLICY, "daily_tokens": 2.5},
        {**POLICY, "monthly_tokens": -1},
        {**POLICY, "embedding_reserve": -1},
        {**POLICY, "chat_model": "forbidden"},
        {**POLICY, "enabled": "false"},
    ):
        assert_problem(
            await call(admin, "PUT", path, invalid), 422, "validation_failed"
        )
    assert_problem(
        await call(admin, "PUT", path, {**POLICY, "embedding_reserve": 61}),
        422,
        "ai-invalid-embedding-reserve",
    )
    assert_problem(
        await auth.client.put("/api/v1" + path, json=POLICY, headers=admin.headers),
        400,
        "idempotency_key_missing",
    )

    policies = [POLICY, {**POLICY, "enabled": False}]
    keys = [str(uuid4()), str(uuid4())]
    responses = await asyncio.gather(
        *(
            call(admin, "PUT", path, policy, key=key)
            for policy, key in zip(policies, keys, strict=True)
        )
    )
    assert sorted(response.status_code for response in responses) == [204, 409]
    winner = next(
        i for i, response in enumerate(responses) if response.status_code == 204
    )
    assert_problem(responses[1 - winner], 409, "ai-settings-stale")
    assert (
        await call(admin, "PUT", path, policies[winner], key=keys[winner])
    ).status_code == 204
    report = (await call(admin, "GET", ADMIN_SETTINGS)).json()
    assert report["policy"] == policies[winner]
    assert report["version"] == 1
    records = await audit_records(auth, "ai.settings.update")
    assert len(records) == 1
    assert records[0].actor_id == UUID(admin.tokens["user"]["id"])
    assert records[0].before is not None
    assert records[0].before["daily_requests"] == auth.settings.ai_daily_requests
    assert records[0].after is not None
    assert records[0].after["monthly_service_quota"] == POLICY["monthly_tokens"]


async def test_live_ai_settings_reporting_warning_and_recovery(  # noqa: PLR0915 - one usage lifecycle
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    settings = auth.settings.model_copy(
        update={
            "ai_model": "anthropic:offline-test",
            "ai_embedding_model": "openai:offline-vector",
            "ai_monthly_tokens": 100,
            "ai_embedding_reserve_tokens": 0,
            "ai_prompt_overhead_tokens": 1,
            "ai_max_output_tokens": 10,
        }
    )
    auth.app.state.settings = settings
    gateway = AiGateway(auth.app.state.session_factory, settings)
    monkeypatch.setattr(
        provider, "infer_model", lambda _: FunctionModel(lambda _m, _i: output(20))
    )
    with time_machine.travel("2026-12-31T23:59:59+00:00", tick=False) as clock:
        user, headers = await ready(auth)
        admin = await sign_in(auth, "admin@staff.example", role=Role.ADMINISTRATOR)
        auth.db.add(MonthlyUsage(month=date(2026, 12, 1), chat_tokens=40))
        await auth.db.commit()

        response = await call(admin, "GET", ADMIN_SETTINGS)
        assert response.status_code == 200, response.text
        assert response.headers["Cache-Control"] == "private, no-store"
        report = response.json()
        assert report["chat_provider"] == "anthropic"
        assert report["chat_model"] == "offline-test"
        assert report["embedding_provider"] == "openai"
        assert report["embedding_model"] == "offline-vector"
        assert report["chat_tokens"] == 40
        assert report["daily"] == []

        assert await gateway.generate_text(user, PROMPT) == "ok"
        await gateway.embed(user, "x", input_type="query")
        report = (await call(admin, "GET", ADMIN_SETTINGS)).json()
        embedding_tokens = report["embedding_tokens"]
        assert embedding_tokens > 0
        assert report["chat_tokens"] == 60
        assert report["daily"] == [
            {
                "day": "2026-12-31",
                "chat_tokens": 20,
                "embedding_tokens": embedding_tokens,
            }
        ]
        assert report["warning_sent"] is False
        assert report["quota_percent"] == pytest.approx(60 + embedding_tokens)

        policy = {
            **POLICY,
            "monthly_tokens": 60 + embedding_tokens,
            "embedding_reserve": 0,
        }
        assert (
            await call(admin, "PUT", f"{ADMIN_SETTINGS}?version=0", policy)
        ).status_code == 204
        report = (await call(admin, "GET", ADMIN_SETTINGS)).json()
        assert report["warning_sent"] is True
        assert report["alert_percent"] == 80
        assert report["monthly_exhausted"] is True
        assert report["quota_percent"] == 100
        assert report["resets_on"] == "2027-01-01"
        usage = (await auth.client.get(USAGE, headers=headers)).json()
        assert usage["daily_requests_remaining"] == 8
        assert usage["monthly_embedding_tokens_remaining"] == 0
        with pytest.raises(ProblemError) as error:
            await gateway.generate_text(user, PROMPT)
        problem(error, "ai-quota-exceeded", 429)

        policy["monthly_tokens"] = 100
        assert (
            await call(admin, "PUT", f"{ADMIN_SETTINGS}?version=1", policy)
        ).status_code == 204
        assert await gateway.generate_text(user, PROMPT) == "ok"

        policy["enabled"] = False
        assert (
            await call(admin, "PUT", f"{ADMIN_SETTINGS}?version=2", policy)
        ).status_code == 204
        for invoke in (
            gateway.generate_text(user, PROMPT),
            gateway.embed(user, "x", input_type="query"),
        ):
            with pytest.raises(ProblemError) as error:
                await invoke
            problem(error, "ai-unavailable", 503)

        policy["enabled"] = True
        assert (
            await call(admin, "PUT", f"{ADMIN_SETTINGS}?version=3", policy)
        ).status_code == 204
        await gateway.embed(user, "x", input_type="query")
        report = (await call(admin, "GET", ADMIN_SETTINGS)).json()
        assert report["monthly_exhausted"] is False
        assert report["warning_sent"] is True

        clock.shift(timedelta(seconds=1))
        report = (await call(admin, "GET", ADMIN_SETTINGS)).json()
        assert report["month"] == "2027-01-01"
        assert report["chat_tokens"] == report["embedding_tokens"] == 0
        assert report["daily"] == []
        assert report["warning_sent"] is False

    warnings = (
        await auth.db.scalars(
            select(OutboxMessage).where(
                OutboxMessage.payload["type"].as_string() == "ai.quota_warning"
            )
        )
    ).all()
    assert len(warnings) == 1
    assert warnings[0].payload["params"] == {"month": "2026-12-01", "percent": 80}
