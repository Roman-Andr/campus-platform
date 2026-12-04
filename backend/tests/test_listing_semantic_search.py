"""Hybrid listing search against PostgreSQL and a deterministic offline model."""

import asyncio
import json
from collections.abc import Iterator, Sequence
from time import monotonic
from typing import Any
from urllib.parse import urlencode
from uuid import UUID
from zoneinfo import ZoneInfo

import httpx2
import pytest
import time_machine
from openai import AsyncOpenAI
from pydantic_ai import models
from pydantic_ai.embeddings import TestEmbeddingModel
from pydantic_ai.embeddings.result import EmbeddingResult, EmbedInputType
from pydantic_ai.embeddings.settings import EmbeddingSettings
from pydantic_ai.exceptions import ModelHTTPError
from sqlalchemy import select, update
from taskiq import InMemoryBroker
from taskiq.kicker import AsyncKicker

from campus.core import clock
from campus.core.config import Settings
from campus.core.outbox import process_outbox
from campus.core.tasks import WorkerResources
from campus.modules.administration.dashboard import Period, ai_statistics
from campus.modules.ai import gateway
from campus.modules.ai.models import AiPolicyRow, DailyUsage, MonthlyUsage
from campus.modules.listings import Listing, indexing
from campus.modules.listings.embedding_models import (
    ListingEmbedding,
    ListingEmbeddingState,
)
from tests.affiliation_helpers import confirm_areas
from tests.test_ai_gateway import AI_CONSENT, CROSS_BORDER, consent
from tests.test_listing_search import search
from tests.test_listings import borrower, owner, publish, request, staff
from tests.test_profile import Account, Places, auth, places

__all__ = ["auth", "borrower", "owner", "places", "staff"]

OLD = "openai:offline-old"
NEW = "openai:offline-new"


class OfflineEmbeddings:
    def __init__(self) -> None:
        self.calls: list[tuple[str, EmbedInputType, str]] = []
        self.delay_query = False
        self.fail_query = False
        self.query_cancelled = asyncio.Event()

    def model(self, name: str, **_kwargs: object) -> TestEmbeddingModel:
        offline = self

        class Model(TestEmbeddingModel):
            async def embed(
                self,
                inputs: str | Sequence[str],
                *,
                input_type: EmbedInputType,
                settings: EmbeddingSettings | None = None,
            ) -> EmbeddingResult:
                assert isinstance(inputs, str)
                offline.calls.append((name, input_type, inputs))
                if input_type == "query":
                    if offline.fail_query:
                        raise ModelHTTPError(503, name)
                    if offline.delay_query:
                        try:
                            await asyncio.sleep(1)
                        finally:
                            offline.query_cancelled.set()
                result = await super().embed(
                    inputs, input_type=input_type, settings=settings
                )
                related = inputs.split()[0] in {"Bicycle", "cycling", "Bikes", "bikes"}
                vector = [1.0, 0.0] if related else [0.0, 1.0]
                result.embeddings = [vector + ([0.0] if name == NEW else [])]
                result.usage.input_tokens = 20
                return result

        return Model()


@pytest.fixture
def offline(monkeypatch: pytest.MonkeyPatch) -> OfflineEmbeddings:
    model = OfflineEmbeddings()
    monkeypatch.setattr(models, "ALLOW_MODEL_REQUESTS", False)
    monkeypatch.setattr(gateway, "infer_embedding_model", model.model)
    return model


def enable(
    account: Account, monkeypatch: pytest.MonkeyPatch, **overrides: Any
) -> WorkerResources:
    settings = Settings(
        **{
            **account.auth.settings.model_dump(),
            "ai_model": "openai:offline",
            "ai_embedding_model": OLD,
            "ai_embedding_reserve_tokens": 10,
            **overrides,
        }
    )
    account.auth.app.state.settings = settings
    monkeypatch.setattr(indexing, "get_settings", lambda: settings)
    sessions = account.auth.app.state.session_factory
    return WorkerResources(settings, sessions.kw["bind"], sessions)


async def grant_ai(account: Account) -> None:
    await consent(account.auth, account.headers, CROSS_BORDER)
    await consent(account.auth, account.headers, AI_CONSENT)


async def patch_title(
    account: Account, item: dict[str, Any], title: str
) -> dict[str, Any]:
    response = await request(
        account,
        "PATCH",
        f"/{item['id']}",
        {
            "title": title,
            "description": item["description"],
            "version": item["version"],
        },
    )
    assert response.status_code == 200, response.text
    updated: dict[str, Any] = response.json()
    return updated


async def test_outbox_indexes_new_and_edited_text_once(
    owner: Account, offline: OfflineEmbeddings, monkeypatch: pytest.MonkeyPatch
) -> None:
    resources = enable(owner, monkeypatch)
    await grant_ai(owner)
    broker = InMemoryBroker()
    broker.state.resources = resources
    broker.register_task(
        indexing.index_listing_task.original_func, indexing.INDEX_TOPIC
    )
    monkeypatch.setattr(
        indexing.index_listing_task,
        "kiq",
        AsyncKicker(indexing.INDEX_TOPIC, broker, {}).kiq,
    )
    await broker.startup()
    try:
        item = await publish(
            owner, title="Bicycle", description="contact a@example.org"
        )
        await process_outbox(resources.sessions, resources.settings)
        await broker.wait_all()
        assert (await search(owner, "cycling"))["items"][0]["id"] == item["id"]
        assert offline.calls[0] == (OLD, "document", "Bicycle\n\ncontact [E1]")

        edited = await patch_title(owner, item, "Desk")
        assert (await search(owner, "cycling"))["items"] == []
        await process_outbox(resources.sessions, resources.settings)
        await broker.wait_all()
        await patch_title(owner, edited, "Desk")
        await process_outbox(resources.sessions, resources.settings)
        await broker.wait_all()
        documents = [call[2] for call in offline.calls if call[1] == "document"]
        assert documents == ["Bicycle\n\ncontact [E1]", "Desk\n\ncontact [E1]"]
    finally:
        await broker.shutdown()


async def test_local_endpoint_indexes_and_searches_without_text_or_tokens(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    resources = enable(
        owner,
        monkeypatch,
        ai_model="",
        ai_embedding_model="openai:harrier-sts",
        ai_embedding_base_url="https://embeddings.invalid/v1",
        ai_embedding_api_key="stub",
        ai_embedding_local=True,
        ai_embedding_timeout=2,
        ai_monthly_tokens=10,
        ai_daily_tokens=1,
    )
    inputs: list[str] = []

    def embed(request: httpx2.Request) -> httpx2.Response:
        assert request.method == "POST"
        assert str(request.url) == "https://embeddings.invalid/v1/embeddings"
        assert request.headers["authorization"] == "Bearer stub"
        body = json.loads(request.content)
        assert body["model"] == "harrier-sts"
        assert "input_type" not in body
        (text,) = body["input"]
        inputs.append(text)
        return httpx2.Response(
            200,
            json={
                "object": "list",
                "model": "harrier-sts",
                "data": [{"index": 0, "object": "embedding", "embedding": [1.0, 0.0]}],
                "usage": {"prompt_tokens": 4, "total_tokens": 4},
            },
        )

    def client(**kwargs: Any) -> AsyncOpenAI:
        assert kwargs["max_retries"] == 0
        return AsyncOpenAI(
            **kwargs,
            http_client=httpx2.AsyncClient(transport=httpx2.MockTransport(embed)),
        )

    monkeypatch.setattr(gateway, "AsyncOpenAI", client)
    day = clock.now().date()
    month = day.replace(day=1)
    async with resources.sessions.begin() as session:
        session.add(MonthlyUsage(month=month, chat_tokens=10))
    item = await publish(owner, title="Bicycle", description="contact a@example.org")
    await indexing.refresh_embeddings(resources)
    assert (await search(owner, "cycling"))["items"][0]["id"] == item["id"]
    assert inputs == ["Bicycle\n\ncontact [E1]", "cycling"]

    async with resources.sessions.begin() as session:
        monthly = await session.get_one(MonthlyUsage, month)
        assert (
            monthly.chat_tokens,
            monthly.embedding_tokens,
            monthly.embedding_reserved,
        ) == (10, 0, 0)
        (daily,) = (await session.scalars(select(DailyUsage))).all()
        assert (daily.requests, daily.tokens, daily.reserved_tokens) == (2, 0, 0)
        (stats,) = await ai_statistics(
            session, Period(day, day, ZoneInfo("UTC")), resources.settings
        )
        assert (stats.requests, stats.input_tokens, stats.estimated_cost_usd) == (
            2,
            8,
            0,
        )
        (await session.get_one(AiPolicyRow, 1)).enabled = False

    assert (await search(owner, "cycling"))["items"] == []
    await patch_title(owner, item, "Bicycle updated")
    await indexing.refresh_embeddings(resources)
    assert len(inputs) == 2


@pytest.mark.parametrize("failure", ["timeout", "provider", "consent"])
async def test_search_falls_back_within_budget(
    owner: Account,
    offline: OfflineEmbeddings,
    monkeypatch: pytest.MonkeyPatch,
    failure: str,
) -> None:
    resources = enable(owner, monkeypatch)
    await grant_ai(owner)
    related = await publish(owner, title="Bicycle")
    literal = await publish(owner, title="Bikes")
    await indexing.refresh_embeddings(resources)
    assert {item["id"] for item in (await search(owner, "bikes"))["items"]} == {
        related["id"],
        literal["id"],
    }
    if failure == "consent":
        await consent(owner.auth, owner.headers, AI_CONSENT, accepted=False)
    offline.calls.clear()
    offline.delay_query = failure == "timeout"
    offline.fail_query = failure == "provider"
    start = monotonic()
    result = await search(owner, "bikes")
    assert monotonic() - start <= 0.8
    assert [item["id"] for item in result["items"]] == [literal["id"]]
    if failure == "timeout":
        await asyncio.wait_for(offline.query_cancelled.wait(), timeout=0.5)
    if failure == "consent":
        assert offline.calls == []


@pytest.fixture
def quota_clock() -> Iterator[time_machine.Traveller]:
    with time_machine.travel("2026-12-31T23:59:55+00:00", tick=False) as traveller:
        yield traveller


async def test_indexing_catches_up_after_monthly_quota_refills(
    quota_clock: time_machine.Traveller,
    owner: Account,
    offline: OfflineEmbeddings,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    resources = enable(owner, monkeypatch, ai_monthly_tokens=24)
    await grant_ai(owner)
    first = await publish(owner, title="Bicycle", description="Test")
    pending = await publish(owner, title="Bikes", description="Test")
    await indexing.refresh_embeddings(resources)
    assert len(offline.calls) == 1
    assert [item["id"] for item in (await search(owner, "bikes"))["items"]] == [
        pending["id"]
    ]
    async with resources.sessions() as session:
        rows = list(await session.scalars(select(ListingEmbedding.listing_id)))
        assert rows == [UUID(first["id"])]
    quota_clock.move_to("2027-01-01T00:00:00+00:00")
    await indexing.refresh_embeddings(resources)
    assert len(offline.calls) == 2
    async with resources.sessions() as session:
        assert set(await session.scalars(select(ListingEmbedding.listing_id))) == {
            UUID(first["id"]),
            UUID(pending["id"]),
        }


async def test_model_change_keeps_serving_old_dimensions_until_cutover(
    owner: Account, offline: OfflineEmbeddings, monkeypatch: pytest.MonkeyPatch
) -> None:
    resources = enable(owner, monkeypatch)
    await grant_ai(owner)
    first = await publish(owner, title="Bicycle")
    later = await publish(owner, title="Bicycle spare")
    await indexing.refresh_embeddings(resources)
    changed = enable(
        owner, monkeypatch, ai_embedding_model=NEW, listing_embedding_batch_size=1
    )
    await indexing.refresh_embeddings(changed)
    assert {item["id"] for item in (await search(owner, "cycling"))["items"]} == {
        first["id"],
        later["id"],
    }
    assert offline.calls[-1][:2] == (OLD, "query")
    await indexing.refresh_embeddings(changed)
    async with changed.sessions() as session:
        state = await session.get_one(ListingEmbeddingState, 1)
        assert state.active_model == NEW
        assert set(await session.scalars(select(ListingEmbedding.dimensions))) == {3}
    assert {item["id"] for item in (await search(owner, "cycling"))["items"]} == {
        first["id"],
        later["id"],
    }
    assert offline.calls[-1][:2] == (NEW, "query")


async def test_hybrid_visibility_filters_and_pagination(  # noqa: PLR0913, PLR0917
    owner: Account,
    borrower: Account,
    staff: Account,
    places: Places,
    offline: OfflineEmbeddings,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    resources = enable(owner, monkeypatch)
    for account in (owner, borrower, staff):
        await grant_ai(account)
    await confirm_areas(owner)
    await confirm_areas(borrower)
    both = await publish(owner, title="Bikes", audience="community")
    semantic = await publish(owner, title="Bicycle")
    hidden = await publish(owner, title="Bikes hidden")
    foreign = await publish(owner, title="Bikes dormitory", visibility="dormitory")
    await indexing.refresh_embeddings(resources)
    await owner.auth.db.execute(
        update(Listing).where(Listing.id == UUID(hidden["id"])).values(status="hidden")
    )
    await owner.auth.db.execute(
        update(Listing)
        .where(Listing.id == UUID(foreign["id"]))
        .values(dormitory_id=places.perm_dormitory)
    )
    await owner.auth.db.commit()
    first = await search(borrower, "bikes", size=1)
    assert [item["id"] for item in first["items"]] == [both["id"]]
    assert first["next_page"]
    calls = len(offline.calls)
    second = await search(borrower, "bikes", size=1, cursor=first["next_page"])
    assert [item["id"] for item in second["items"]] == [semantic["id"]]
    assert second["next_page"] is None
    assert len(offline.calls) == calls
    assert [item["id"] for item in (await search(staff, "bikes"))["items"]] == [
        both["id"]
    ]
    assert (await search(borrower, "bikes", area="dormitory"))["items"] == []
    invalid = await request(
        borrower, "GET", "?" + urlencode({"q": "cycling", "cursor": first["next_page"]})
    )
    assert invalid.status_code == 400
