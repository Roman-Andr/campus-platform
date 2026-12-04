"""Public interface of the campus reference."""

from campus.modules.reference.api import router
from campus.modules.reference.documents import router as admin_router
from campus.modules.reference.indexing import register_reference_index

__all__ = ["admin_router", "register_reference_index", "router"]
