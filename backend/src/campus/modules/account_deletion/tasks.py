"""Taskiq adapter shared by the scheduler and worker."""

from typing import Annotated

from taskiq import AsyncBroker, Context, TaskiqDepends

from campus.core.config import Settings
from campus.core.tasks import WorkerResources
from campus.modules.account_deletion.service import anonymize_due_accounts

ACCOUNT_DELETION_TASK = "campus.accounts.anonymize_due"


async def _run(context: Annotated[Context, TaskiqDepends()]) -> int:
    resources: WorkerResources = context.state.resources
    return await anonymize_due_accounts(resources.sessions, resources.settings)


def register_deletion_task(broker: AsyncBroker, settings: Settings) -> None:
    broker.register_task(
        _run,
        ACCOUNT_DELETION_TASK,
        schedule=[
            {"cron": settings.account_deletion_cron, "schedule_id": "account-deletion"}
        ],
    )
