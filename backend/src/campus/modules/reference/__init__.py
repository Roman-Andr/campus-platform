"""Public interface of the campus reference."""

from campus.modules.reference.api import router
from campus.modules.reference.documents import router as admin_router
from campus.modules.reference.indexing import register_reference_index
from campus.modules.reference.retrieval import reference_search

__all__ = ["admin_router", "reference_search", "register_reference_index", "router"]
