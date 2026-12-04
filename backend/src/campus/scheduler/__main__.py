"""Entry point of the scheduler process: ``campus-scheduler``.

Sends the periodic tasks to the queue on their cron schedules (Taskiq
scheduler); the worker runs them. On start it sends the deadline task at
once, so deadlines missed while the scheduler was down are processed
without waiting for the next minute.
"""

import asyncio
import contextlib

import structlog
from taskiq import AsyncBroker, TaskiqScheduler
from taskiq.api import run_scheduler_task
from taskiq.schedule_sources import LabelScheduleSource

from campus.core.config import get_settings
from campus.core.metrics import Metrics, metrics_server
from campus.core.observability import configure_observability
from campus.core.runtime import run_until_signal
from campus.core.tasks import DEADLINES_TASK, create_broker, kick
from campus.modules.account_deletion import register_deletion_task
from campus.modules.communities import register_publication_tasks
from campus.modules.data_exports import register_data_export_task
from campus.modules.forum import register_forum_embedding_schedule
from campus.modules.identity import register_annual_status_tasks
from campus.modules.listings import (
    register_listing_index_schedule,
    register_saved_search_schedule,
)
from campus.modules.profiles import register_skill_embedding_schedule
from campus.modules.reference import register_reference_index
from campus.modules.weekly_digest import register_weekly_digest_schedule

logger = structlog.get_logger(__name__)


async def serve(stop: asyncio.Event) -> None:
    """Send scheduled tasks until ``stop`` is set."""
    settings = get_settings()
    metrics = Metrics(settings, "scheduler")
    broker = create_broker(settings, metrics)
    register_annual_status_tasks(broker, settings)
    register_deletion_task(broker, settings)
    register_publication_tasks(broker, settings)
    register_data_export_task(broker, settings)
    register_listing_index_schedule(broker, settings)
    register_reference_index(broker, settings)
    register_forum_embedding_schedule(broker, settings)
    register_skill_embedding_schedule(broker, settings)
    register_saved_search_schedule(broker, settings)
    register_weekly_digest_schedule(broker, settings)
    await broker.startup()
    logger.info("scheduler_started")
    async with metrics_server(metrics):
        await _serve_started(broker, stop)


async def _serve_started(broker: AsyncBroker, stop: asyncio.Event) -> None:
    try:
        scheduler = TaskiqScheduler(broker, sources=[LabelScheduleSource(broker)])
        await kick(broker, DEADLINES_TASK)
        loop = asyncio.create_task(run_scheduler_task(scheduler), name="scheduler")
        await stop.wait()
        loop.cancel()
        with contextlib.suppress(asyncio.CancelledError):
            await loop
    finally:
        await broker.shutdown()
        logger.info("scheduler_stopped")


def main() -> None:
    """Start the scheduler process."""
    configure_observability(get_settings(), process="scheduler")
    asyncio.run(run_until_signal(serve))


if __name__ == "__main__":
    main()
