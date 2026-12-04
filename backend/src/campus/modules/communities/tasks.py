"""Scheduled publication retention and club inactivity checks."""

from typing import Annotated

from taskiq import AsyncBroker, Context, TaskiqDepends

from campus.core.config import Settings
from campus.core.tasks import WorkerResources
from campus.modules.communities.catalog import mark_inactive_clubs
from campus.modules.communities.media import purge_publications
from campus.modules.publications import purge_comments


async def _purge(context: Annotated[Context, TaskiqDepends()]) -> int:
    resources: WorkerResources = context.state.resources
    async with resources.sessions.begin() as session:
        purged = await purge_publications(session, resources.settings)
        await purge_comments(session, resources.settings)
        return purged


async def _mark_inactive(context: Annotated[Context, TaskiqDepends()]) -> int:
    resources: WorkerResources = context.state.resources
    async with resources.sessions.begin() as session:
        return await mark_inactive_clubs(session, resources.settings)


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
    broker.register_task(
        _mark_inactive,
        "campus.clubs.mark_inactive",
        schedule=[
            {
                "cron": settings.club_inactivity_cron,
                "schedule_id": "club-inactivity",
            }
        ],
    )
