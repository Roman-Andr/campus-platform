"""Community page API and scheduled maintenance."""

from campus.modules.communities import moderation as _moderation  # noqa: F401 - adapter registration
from campus.modules.communities.api import admin_router, router
from campus.modules.communities.tasks import register_publication_tasks

__all__ = ["admin_router", "register_publication_tasks", "router"]
