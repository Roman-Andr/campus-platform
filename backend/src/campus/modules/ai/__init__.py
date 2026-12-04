"""Public interface for the AI gateway."""

from campus.modules.ai.admin_api import router as admin_router
from campus.modules.ai.api import router
from campus.modules.ai.assistant import action_router as assistant_action_router
from campus.modules.ai.assistant import router as assistant_router
from campus.modules.ai.assistant import stream_router as assistant_stream_router
from campus.modules.ai.gateway import AiGateway, Embedding
from campus.modules.ai.models import ActionState, AssistantAction, RequestCharge
from campus.modules.ai.policy import ai_enabled, policy_row
from campus.modules.ai.provider_health import TextProviderHealth
from campus.modules.ai.query_vectors import query_embedding
from campus.modules.ai.usage import service_embeddings_available
from campus.modules.ai.vectors import INDEX_DIMENSIONS, embedding_model, index_vector

__all__ = [
    "INDEX_DIMENSIONS",
    "ActionState",
    "AiGateway",
    "AssistantAction",
    "Embedding",
    "RequestCharge",
    "TextProviderHealth",
    "admin_router",
    "ai_enabled",
    "assistant_action_router",
    "assistant_router",
    "assistant_stream_router",
    "embedding_model",
    "index_vector",
    "policy_row",
    "query_embedding",
    "router",
    "service_embeddings_available",
]
