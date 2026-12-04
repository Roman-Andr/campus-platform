"""Scheduled retention for publication evidence."""

from typing import Annotated

from taskiq import AsyncBroker, Context, TaskiqDepends

from campus.core.config import Settings
from campus.core.tasks import WorkerResources
from campus.modules.communities.media import purge_publications
from campus.modules.publications import purge_comments


async def _purge(context: Annotated[Context, TaskiqDepends()]) -> int:
    resources: WorkerResources = context.state.resources
    async with resources.sessions.begin() as session:
        purged = await purge_publications(session, resources.settings)
        await purge_comments(session, resources.settings)
        return purged


def register_publication_tasks(broker: AsyncBroker, settings: Settings) -> None:
    broker.register_task(
        _purge,
        "campus.publications.purge",
        schedule=[
            {
                "cron": settings.publication_cleanup_cron,
                "schedule_id": "publication-cleanup",
            }
        ],
    )
