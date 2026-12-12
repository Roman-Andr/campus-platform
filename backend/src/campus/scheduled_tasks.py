"""Register domain schedules on the worker and scheduler brokers."""

from taskiq import AsyncBroker

from campus.core.config import Settings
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


def register_scheduled_tasks(broker: AsyncBroker, settings: Settings) -> None:
    """Register the same task definitions in both process entry points."""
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
