import asyncio
import json
from datetime import UTC, datetime, timedelta
from importlib import import_module
from pathlib import Path
from typing import Any
from uuid import uuid4

import pytest
import time_machine
from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncEngine, AsyncSession, async_sessionmaker
from taskiq import Context, InMemoryBroker

from campus.core import clock
from campus.core.config import Settings
from campus.core.db import create_session_factory
from campus.core.deadlines import Deadline, delete_finished_deadlines
from campus.core.idempotency import IdempotencyKey
from campus.core.logging import configure_logging
from campus.core.outbox import OutboxMessage, delete_finished_messages
from campus.core.retention import delete_batch, delete_batches, retention_inventory
from campus.core.tasks import (
    Cleanup,
    CleanupRunError,
    WorkerResources,
    _cleanups,
    _delete_expired,
    _purge_idempotency,
    register_cleanup,
    run_cleanups,
)

START = datetime(2025, 3, 1, 12, tzinfo=UTC)


@pytest.fixture
def sessions(engine: AsyncEngine) -> async_sessionmaker[AsyncSession]:
    return create_session_factory(engine)


@pytest.fixture
def registry(monkeypatch: pytest.MonkeyPatch) -> dict[str, Cleanup]:
    cleanups: dict[str, Cleanup] = {}
    monkeypatch.setattr("campus.core.tasks._cleanups", cleanups)
    return cleanups


def add_keys(session: AsyncSession, expires_at: datetime, count: int) -> None:
    session.add_all(
        IdempotencyKey(
            scope="anonymous",
            key=uuid4(),
            fingerprint=bytes(32),
            created_at=expires_at - timedelta(days=1),
            expires_at=expires_at,
        )
        for _ in range(count)
    )


async def key_count(sessions: async_sessionmaker[AsyncSession]) -> int:
    async with sessions() as session:
        return (
            await session.scalar(select(func.count()).select_from(IdempotencyKey)) or 0
        )


@pytest.mark.parametrize(("offset", "deleted"), [(-1, 1), (0, 1), (1, 0)])
async def test_idempotency_expiry_boundary(
    sessions: async_sessionmaker[AsyncSession], offset: int, deleted: int
) -> None:
    with time_machine.travel(START, tick=False):
        async with sessions() as session, session.begin():
            add_keys(session, clock.now() + timedelta(microseconds=offset), 1)
        assert await _purge_idempotency(sessions, Settings()) == {"keys": deleted}
        assert await _purge_idempotency(sessions, Settings()) == {"keys": 0}
    assert await key_count(sessions) == 1 - deleted


async def test_downtime_catches_up_in_bounded_committed_batches(
    sessions: async_sessionmaker[AsyncSession],
) -> None:
    settings = Settings(cleanup_batch_size=2, cleanup_max_batches=2)
    with time_machine.travel(START, tick=False):
        async with sessions() as session, session.begin():
            add_keys(session, START - timedelta(days=40), 9)
            add_keys(session, START + timedelta(microseconds=1), 1)
        for deleted, remaining in [(4, 6), (4, 2), (1, 1), (0, 1)]:
            assert await _purge_idempotency(sessions, settings) == {"keys": deleted}
            assert await key_count(sessions) == remaining


async def test_concurrent_cleanups_skip_locks_and_delete_each_expired_key_once(
    sessions: async_sessionmaker[AsyncSession],
) -> None:
    settings = Settings(cleanup_batch_size=2, cleanup_max_batches=5)
    with time_machine.travel(START, tick=False):
        async with sessions() as session, session.begin():
            add_keys(session, START, 17)
            add_keys(session, START + timedelta(days=1), 1)
        async with sessions() as locked, locked.begin():
            key = await locked.scalar(
                select(IdempotencyKey)
                .where(IdempotencyKey.expires_at <= START)
                .limit(1)
                .with_for_update()
            )
            assert key is not None
            results = await asyncio.wait_for(
                asyncio.gather(
                    *(_purge_idempotency(sessions, settings) for _ in range(4))
                ),
                timeout=5,
            )
            assert sum(r["keys"] for r in results) == 16
            assert await key_count(sessions) == 2
        assert await _purge_idempotency(sessions, settings) == {"keys": 1}
        assert await _purge_idempotency(sessions, settings) == {"keys": 0}


async def test_reclaimed_key_is_not_deleted_by_concurrent_cleanup(
    sessions: async_sessionmaker[AsyncSession],
) -> None:
    with time_machine.travel(START, tick=False):
        async with sessions() as session, session.begin():
            add_keys(session, START, 1)
        async with sessions() as renewal, renewal.begin():
            await renewal.execute(
                update(IdempotencyKey).values(expires_at=START + timedelta(days=1))
            )
            assert await asyncio.wait_for(
                _purge_idempotency(sessions, Settings()), timeout=5
            ) == {"keys": 0}
        assert await _purge_idempotency(sessions, Settings()) == {"keys": 0}
        assert await key_count(sessions) == 1


async def test_batch_rollback_preserves_rows(
    sessions: async_sessionmaker[AsyncSession],
) -> None:
    async with sessions() as session, session.begin():
        add_keys(session, START, 3)
    async with sessions() as session:
        assert (
            await delete_batch(
                session, IdempotencyKey, IdempotencyKey.expires_at <= START, limit=2
            )
            == 2
        )
        await session.rollback()
    assert await key_count(sessions) == 3


async def test_database_cleanup_stops_at_batch_budget_and_then_catches_up(
    sessions: async_sessionmaker[AsyncSession],
) -> None:
    settings = Settings(cleanup_batch_size=2, cleanup_max_batches=2)
    async with sessions() as session, session.begin():
        add_keys(session, START, 5)
    for deleted in (4, 1, 0):
        assert (
            await delete_batches(
                sessions, settings, IdempotencyKey, IdempotencyKey.expires_at <= START
            )
            == deleted
        )
    assert await key_count(sessions) == 0


@pytest.mark.parametrize("model", [OutboxMessage, Deadline])
@pytest.mark.parametrize(("offset", "deleted"), [(-1, 1), (0, 0), (1, 0)])
async def test_processed_job_retention_boundary(
    sessions: async_sessionmaker[AsyncSession],
    model: type[OutboxMessage] | type[Deadline],
    offset: int,
    deleted: int,
) -> None:
    settings = Settings()
    cutoff = START - timedelta(days=7)
    values: dict[str, Any] = {
        "topic": "test.retention",
        "payload": {},
        "available_at": cutoff,
        "processed_at": cutoff + timedelta(microseconds=offset),
    }
    if model is Deadline:
        values["due_at"] = cutoff
    async with sessions() as session, session.begin():
        session.add(model(**values))
    cleanup = (
        delete_finished_messages
        if model is OutboxMessage
        else delete_finished_deadlines
    )
    with time_machine.travel(START, tick=False):
        assert await cleanup(sessions, settings) == deleted
        assert await cleanup(sessions, settings) == 0


@pytest.mark.parametrize(
    "state", ["pending", "failed", "retry", "failed_and_processed"]
)
async def test_unsuccessful_outbox_is_never_purged_as_successful(
    sessions: async_sessionmaker[AsyncSession], state: str
) -> None:
    old = START - timedelta(days=40)
    async with sessions() as session, session.begin():
        session.add(
            OutboxMessage(
                topic="test.retention",
                payload={},
                available_at=old,
                failed_at=old if state in {"failed", "failed_and_processed"} else None,
                processed_at=old if state == "failed_and_processed" else None,
                attempts=1 if state == "retry" else 0,
                last_error="ConnectionError" if state == "retry" else None,
            )
        )
    with time_machine.travel(START, tick=False):
        assert await delete_finished_messages(sessions, Settings()) == 0
    async with sessions() as session:
        assert (
            await session.scalar(select(func.count()).select_from(OutboxMessage)) == 1
        )


async def test_failed_handler_does_not_hide_failure_or_block_remaining_handlers(
    sessions: async_sessionmaker[AsyncSession], registry: dict[str, Cleanup]
) -> None:
    seen = []

    @register_cleanup("broken")
    async def broken(
        _sessions: async_sessionmaker[AsyncSession], _settings: Settings
    ) -> dict[str, int]:
        seen.append("broken")
        raise ValueError("student@university.example")

    @register_cleanup("partial")
    async def partial(
        _sessions: async_sessionmaker[AsyncSession], _settings: Settings
    ) -> dict[str, int]:
        seen.append("partial")
        return {"deleted": 1, "failed": 2}

    @register_cleanup("healthy")
    async def healthy(
        _sessions: async_sessionmaker[AsyncSession], _settings: Settings
    ) -> dict[str, int]:
        seen.append("healthy")
        return {"rows": 3}

    assert len(registry) == 3
    report = await run_cleanups(sessions, Settings())
    assert seen == ["broken", "partial", "healthy"]
    assert report["status"] == "failed"
    assert report["results"] == {
        "broken": {"status": "failed", "error": "ValueError"},
        "partial": {"status": "failed", "counts": {"deleted": 1, "failed": 2}},
        "healthy": {"status": "ok", "counts": {"rows": 3}},
    }
    assert "student@" not in json.dumps(report)


async def test_timeout_continues_with_the_next_handler(
    registry: dict[str, Cleanup],
) -> None:
    cancelled = asyncio.Event()

    @register_cleanup("stuck")
    async def stuck(
        _sessions: async_sessionmaker[AsyncSession], _settings: Settings
    ) -> dict[str, int]:
        try:
            await asyncio.Event().wait()
        finally:
            cancelled.set()
        return {}

    async def healthy(
        _sessions: async_sessionmaker[AsyncSession], _settings: Settings
    ) -> dict[str, int]:
        # Keep the short timeout about orchestration, not PostgreSQL latency.
        assert cancelled.is_set()
        return {"keys": 0}

    registry["healthy"] = healthy
    report = await run_cleanups(
        async_sessionmaker(),
        Settings(cleanup_handler_timeout=timedelta(milliseconds=20)),
    )
    assert cancelled.is_set()
    assert report["status"] == "failed"
    assert report["results"]["stuck"] == {"status": "failed", "error": "TimeoutError"}
    assert report["results"]["healthy"] == {"status": "ok", "counts": {"keys": 0}}


async def test_task_surfaces_the_failed_report(
    sessions: async_sessionmaker[AsyncSession],
    registry: dict[str, Cleanup],
    engine: AsyncEngine,
) -> None:
    @register_cleanup("broken")
    async def broken(
        _sessions: async_sessionmaker[AsyncSession], _settings: Settings
    ) -> dict[str, int]:
        return {"failed": 1}

    broker = InMemoryBroker()
    broker.state.resources = WorkerResources(
        settings=Settings(), engine=engine, sessions=sessions
    )
    context = Context(message=None, broker=broker)  # type: ignore[arg-type]
    with pytest.raises(CleanupRunError) as error:
        await _delete_expired(context)
    assert error.value.report["status"] == "failed"
    assert len(registry) == 1


async def test_cancellation_rolls_back_instead_of_running_more_handlers(
    sessions: async_sessionmaker[AsyncSession], registry: dict[str, Cleanup]
) -> None:
    @register_cleanup("cancelled")
    async def cancelled(
        _sessions: async_sessionmaker[AsyncSession], _settings: Settings
    ) -> dict[str, int]:
        raise asyncio.CancelledError

    registry["healthy"] = _purge_idempotency
    with pytest.raises(asyncio.CancelledError):
        await run_cleanups(sessions, Settings())


def test_inventory_reports_actual_owners_and_missing_modules() -> None:
    inventory = {row["data"]: row for row in retention_inventory(Settings(), ())}
    expected = {
        "idempotency_keys": 1,
        "processed_outbox": 7,
        "archived_listings_and_photos": 365,
        "moderation_audit": 1096,
        "hidden_message_versions": 30,
        "empty_chats_and_photos": 365,
        "exports": 7,
        "registration_guards": 1095,
        "inactive_alumni": 1095,
        "application_logs": 30,
        "error_events": 30,
        "assistant_history": 30,
        "expired_sign_in_codes": 1,
        "finished_sessions": 7,
        "used_refresh_tokens": 30,
    }
    for data, days in expected.items():
        assert (
            inventory[data]["retention_seconds"] == timedelta(days=days).total_seconds()
        )
        assert inventory[data]["owner"]
        assert inventory[data]["entrypoint"]
    assert inventory["processed_outbox"]["status"] == "missing"
    assert inventory["application_logs"]["status"] == "not_configured"
    assert inventory["error_events"]["status"] == "external"
    assert inventory["exports"]["status"] == "external"
    assert all("counts" not in policy for policy in inventory.values())


def test_inventory_matches_current_registered_consumers() -> None:
    inventory = retention_inventory(Settings(), _cleanups)
    assert all(row["status"] != "missing" for row in inventory)
    for row in inventory:
        if row["status"] == "registered":
            module, _, name = row["entrypoint"].rpartition(".")
            assert callable(getattr(import_module(module), name))


def test_inventory_uses_configured_retention_and_enabled_log_sink() -> None:
    settings = Settings(
        log_directory=Path("/var/log/campus"),
        log_retention=timedelta(days=15),
        outbox_retention=timedelta(days=10),
        sign_in_code_retention=timedelta(),
    )
    inventory = {row["data"]: row for row in retention_inventory(settings, _cleanups)}
    assert inventory["application_logs"]["status"] == "registered"
    assert inventory["application_logs"]["retention_seconds"] == 15 * 86400
    assert inventory["processed_outbox"]["retention_seconds"] == 10 * 86400
    assert inventory["expired_sign_in_codes"]["retention_seconds"] == 0


async def test_success_report_is_structured_without_personal_data(
    sessions: async_sessionmaker[AsyncSession],
    registry: dict[str, Cleanup],
    capsys: pytest.CaptureFixture[str],
) -> None:
    registry["idempotency"] = _purge_idempotency
    settings = Settings()
    configure_logging(settings, process="worker")
    fresh_expiry = START + timedelta(days=1)
    with time_machine.travel(START, tick=False):
        async with sessions.begin() as session:
            add_keys(session, START - timedelta(microseconds=1), 1)
            add_keys(session, fresh_expiry, 1)
        report = await run_cleanups(sessions, settings)
    async with sessions() as session:
        assert list(await session.scalars(select(IdempotencyKey.expires_at))) == [
            fresh_expiry
        ]

    log = json.loads(capsys.readouterr().out.splitlines()[-1])
    assert report["status"] == "ok"
    assert report["results"] == {"idempotency": {"status": "ok", "counts": {"keys": 1}}}
    assert log["event"] == "cleanup_completed"
    assert log["results"] == report["results"]
    assert log["inventory"] == report["inventory"]
