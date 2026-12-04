"""Public interface of the public profile module."""

from campus.modules.profiles.affiliation_api import (
    admin_router as affiliation_admin_router,
)
from campus.modules.profiles.affiliation_api import router as affiliation_router
from campus.modules.profiles.api import router
from campus.modules.profiles.discovery import skill_search
from campus.modules.profiles.official_list_api import (
    router as official_list_admin_router,
)
from campus.modules.profiles.skill_embeddings import register_skill_embedding_schedule
from campus.modules.profiles.skill_matches import router as skill_matches_router

__all__ = [
    "affiliation_admin_router",
    "affiliation_router",
    "official_list_admin_router",
    "register_skill_embedding_schedule",
    "router",
    "skill_matches_router",
    "skill_search",
]
