"""Synthetic errors through the existing process entry points on a disposable stack."""

import asyncio
import logging
import sys
from uuid import UUID

import httpx2
import sentry_sdk
from sqlalchemy import text

from campus.api.app import create_app
from campus.core.config import get_settings
from campus.core.tasks import DEADLINES_TASK, create_broker, kick, worker_resources
from campus.scheduler import __main__ as scheduler
from campus.worker import __main__ as worker
from campus.worker.receiver import receive_tasks

REQUEST_ID = "a57e100934a0463aae2c195dcf4ef3ca"
TASK_ID = "acdae491fc324212935933f5e74ab62f"
PRIVATE_TEXT = "A Student student@example.invalid smoke-cookie-secret"


async def probe_api():
    app = create_app()

    @app.get("/_reporting_check")
    async def fail():
        raise ValueError(PRIVATE_TEXT)

    transport = httpx2.ASGITransport(app=app, raise_app_exceptions=False)
    async with httpx2.AsyncClient(transport=transport, base_url="http://api") as client:
        error = await client.get(
            "/_reporting_check",
            params={"value": PRIVATE_TEXT},
            headers={"X-Request-ID": str(UUID(REQUEST_ID)), "Cookie": PRIVATE_TEXT},
        )
        assert error.status_code == 500, error.status_code
        assert (await client.get("/api/v1/health")).status_code == 200
        reference = await client.get(
            "/api/v1/university/cities",
            headers={"X-Client-Platform": "web", "X-Client-Version": "1.0.0"},
        )
        assert reference.status_code == 200, reference.status_code


async def probe_worker(stop):
    broker = create_broker(get_settings())
    broker.is_worker_process = True
    completed = asyncio.Event()

    @broker.task
    async def fail():
        raise ValueError(PRIVATE_TEXT)

    @broker.task
    async def succeed():
        async with worker_resources(broker).sessions() as session:
            assert await session.scalar(text("SELECT 1")) == 1
        completed.set()

    await broker.startup()
    try:
        await fail.kicker().with_task_id(TASK_ID).kiq()
        await succeed.kiq()
        async with asyncio.TaskGroup() as group:
            group.create_task(receive_tasks(broker, stop))
            try:
                await asyncio.wait_for(completed.wait(), timeout=15)
            finally:
                stop.set()
    finally:
        await broker.shutdown()


async def probe_scheduler(_stop):
    broker = create_broker(get_settings())
    await broker.startup()
    try:
        await kick(broker, DEADLINES_TASK)
        try:
            raise ValueError(PRIVATE_TEXT)
        except ValueError:
            logging.getLogger("probe_scheduler").exception("Controlled scheduler error")
    finally:
        await broker.shutdown()


match sys.argv[1]:
    case "api":
        asyncio.run(probe_api())
    case "worker":
        worker.serve = probe_worker
        worker.main()
    case "scheduler":
        scheduler.serve = probe_scheduler
        scheduler.main()
    case _:
        raise SystemExit("Expected api, worker or scheduler")

sentry_sdk.flush(timeout=5)
