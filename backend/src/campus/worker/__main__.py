"""Entry point of the worker process: ``campus-worker``.

Runs two independent outbox relays and the Taskiq receiver, which runs
tasks from Redis (the periodic tasks of the scheduler and module tasks).

On the signal the loops stop taking new work and finish the running one
within ``CAMPUS_WORKER_SHUTDOWN_TIMEOUT``; what is still running then is
cancelled (its transaction rolls back and the job is retried later). The
database and Redis are closed only after that.
"""

import asyncio
import contextlib

import structlog
from sqlalchemy import or_
from taskiq import AsyncBroker

import campus.core.mail  # noqa: F401 - registers the mail handler
from campus import modules
from campus.core.config import Settings, get_settings
from campus.core.metrics import Metrics, metrics_server
from campus.core.observability import configure_observability
from campus.core.outbox import OutboxMessage, relay_outbox
from campus.core.runtime import run_until_signal
from campus.core.tasks import create_broker, worker_resources
from campus.scheduled_tasks import register_scheduled_tasks
from campus.worker.receiver import receive_tasks

logger = structlog.get_logger(__name__)

# Keep publications in the same ordered stream as access revocation and
# session disconnects. Neither a slow notification provider nor a flood of
# chat messages should block progress in the other stream.
_REALTIME = or_(
    OutboxMessage.topic.like("chat.%"),
    OutboxMessage.topic.like("realtime.%"),
    OutboxMessage.topic == "identity.sessions_revoked",
    OutboxMessage.topic.like("identity.session.%"),
)


async def serve(stop: asyncio.Event) -> None:
    """Relay the outbox and run queued tasks until ``stop`` is set."""
    modules.import_all()
    settings = get_settings()
    metrics = Metrics(settings, "worker")
    broker = create_broker(settings, metrics)
    register_scheduled_tasks(broker, settings)
    broker.is_worker_process = True
    await broker.startup()
    logger.info("worker_started")
    async with metrics_server(metrics):
        await _serve_started(broker, settings, stop)


async def _serve_started(
    broker: AsyncBroker, settings: Settings, stop: asyncio.Event
) -> None:
    try:
        resources = worker_resources(broker)
        loops = [
            asyncio.create_task(receive_tasks(broker, stop), name="receiver"),
            asyncio.create_task(
                relay_outbox(resources.sessions, settings, stop, _REALTIME),
                name="outbox-realtime",
            ),
            asyncio.create_task(
                relay_outbox(resources.sessions, settings, stop, ~_REALTIME),
                name="outbox",
            ),
        ]
        await stop.wait()
        _, overdue = await asyncio.wait(
            loops, timeout=settings.worker_shutdown_timeout.total_seconds()
        )
        for loop in overdue:
            loop.cancel()
        for loop in loops:
            with contextlib.suppress(asyncio.CancelledError):
                await loop
    finally:
        await broker.shutdown()
        logger.info("worker_stopped")


def main() -> None:
    """Start the worker process."""
    configure_observability(get_settings(), process="worker")
    asyncio.run(run_until_signal(serve))


if __name__ == "__main__":
    main()
