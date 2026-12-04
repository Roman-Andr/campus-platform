"""Forum APIs and their complaint adapter."""

from campus.modules.forum.admin import admin_router
from campus.modules.forum.api import router

__all__ = ["admin_router", "router"]
