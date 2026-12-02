"""Public interface of the public profile module."""

from campus.modules.profiles.affiliation_api import (
    admin_router as affiliation_admin_router,
)
from campus.modules.profiles.affiliation_api import router as affiliation_router
from campus.modules.profiles.api import router

__all__ = ["affiliation_admin_router", "affiliation_router", "router"]
