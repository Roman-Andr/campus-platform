"""Forum APIs and their complaint adapter."""

from campus.modules.forum.admin import admin_router
from campus.modules.forum.api import router
from campus.modules.forum.indexing import register_forum_embedding_schedule
from campus.modules.forum.search import forum_search

__all__ = [
    "admin_router",
    "forum_search",
    "register_forum_embedding_schedule",
    "router",
]
