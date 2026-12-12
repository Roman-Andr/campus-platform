"""Worker and scheduler register the same ordered schedules before startup."""

import asyncio
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from types import ModuleType
from unittest.mock import Mock

import pytest
from taskiq import InMemoryBroker, async_shared_broker

from campus import modules
from campus.core.config import Settings
from campus.core.metrics import Metrics
from campus.core.tasks import configure_broker
from campus.scheduler import __main__ as scheduler_main
from campus.worker import __main__ as worker_main

SCHEDULES = [
    ("campus.deadlines.process_due", "deadlines", "deadlines_cron"),
    ("campus.cleanup.delete_expired", "cleanup", "cleanup_cron"),
    (
        "campus.identity.annual_status.remind",
        "annual-status-reminders",
        "annual_status_reminders_cron",
    ),
    (
        "campus.identity.annual_status.transition",
        "annual-status-transitions",
        "annual_status_transitions_cron",
    ),
    ("campus.accounts.anonymize_due", "account-deletion", "account_deletion_cron"),
    ("campus.publications.purge", "publication-cleanup", "publication_cleanup_cron"),
    ("campus.clubs.mark_inactive", "club-inactivity", "club_inactivity_cron"),
    ("campus.data_exports.process_due", "data-exports", "data_export_cron"),
    ("campus.listings.refresh_embeddings", None, "listing_embedding_cron"),
    ("campus.reference.refresh_index", None, "reference_index_cron"),
    ("campus.forum.refresh_embeddings", None, "forum_embedding_cron"),
    ("campus.profiles.refresh_skill_embeddings", None, "skill_embedding_cron"),
    ("campus.listings.check_saved_searches", None, "deadlines_cron"),
    ("campus.weekly_digest.generate", None, "deadlines_cron"),
]


@pytest.mark.parametrize(
    "module", [worker_main, scheduler_main], ids=["worker", "scheduler"]
)
@pytest.mark.parametrize("custom_crons", [False, True], ids=["defaults", "custom"])
async def test_process_registers_schedules_before_startup(
    module: ModuleType,
    custom_crons: bool,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    worker = module is worker_main
    stop = asyncio.Event()
    cron_fields = dict.fromkeys(field for _, _, field in SCHEDULES)
    settings = Settings()
    if custom_crons:
        settings = settings.model_copy(
            update={
                field: f"{index} 11 * * *" for index, field in enumerate(cron_fields)
            }
        )
    broker = InMemoryBroker()
    register = Mock(wraps=broker.register_task)
    trace: list[str] = []

    def create(chosen: Settings, _metrics: Metrics) -> InMemoryBroker:
        assert chosen is settings
        trace.append("create-broker")
        configure_broker(broker, chosen)
        return broker

    async def startup() -> None:
        trace.append("startup")
        assert broker.is_worker_process is worker
        assert [call.args[1] for call in register.call_args_list] == [
            task for task, _, _ in SCHEDULES
        ]
        assert [
            (task, registration.labels)
            for task, registration in broker.local_task_registry.items()
        ] == [
            (
                task,
                {
                    "schedule": [
                        {"cron": getattr(settings, field), "schedule_id": label or task}
                    ]
                },
            )
            for task, label, field in SCHEDULES
        ]

    @asynccontextmanager
    async def metrics_server(_metrics: Metrics) -> AsyncIterator[None]:
        trace.append("metrics-start")
        yield
        trace.append("metrics-stop")

    async def serve_started(*args: object) -> None:
        trace.append("serve-started")
        assert args == ((broker, settings, stop) if worker else (broker, stop))

    monkeypatch.setattr(async_shared_broker, "default_broker", lambda _broker: None)
    monkeypatch.setattr(modules, "import_all", lambda: trace.append("import-all"))
    monkeypatch.setattr(broker, "register_task", register)
    monkeypatch.setattr(broker, "startup", startup)
    monkeypatch.setattr(module, "get_settings", lambda: settings)
    monkeypatch.setattr(module, "create_broker", create)
    monkeypatch.setattr(module, "metrics_server", metrics_server)
    monkeypatch.setattr(module, "_serve_started", serve_started)

    await module.serve(stop)

    assert trace == (["import-all"] if worker else []) + [
        "create-broker",
        "startup",
        "metrics-start",
        "serve-started",
        "metrics-stop",
    ]
