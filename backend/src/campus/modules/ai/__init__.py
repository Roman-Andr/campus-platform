"""Public interface for the AI gateway."""

from campus.modules.ai.admin_api import router as admin_router
from campus.modules.ai.api import router
from campus.modules.ai.gateway import AiGateway, Embedding

__all__ = ["AiGateway", "Embedding", "admin_router", "router"]
