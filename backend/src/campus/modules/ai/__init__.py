"""Public interface for the AI gateway."""

from campus.modules.ai.api import router
from campus.modules.ai.gateway import AiGateway, Embedding

__all__ = ["AiGateway", "Embedding", "router"]
