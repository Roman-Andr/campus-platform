"""Public interface for the AI gateway."""

from campus.modules.ai.admin_api import router as admin_router
from campus.modules.ai.api import router
from campus.modules.ai.assistant import action_router as assistant_action_router
from campus.modules.ai.assistant import router as assistant_router
from campus.modules.ai.assistant import stream_router as assistant_stream_router
from campus.modules.ai.gateway import AiGateway, Embedding
from campus.modules.ai.models import ActionState, AssistantAction, RequestCharge
from campus.modules.ai.policy import policy_row
from campus.modules.ai.provider_health import TextProviderHealth

__all__ = [
    "ActionState",
    "AiGateway",
    "AssistantAction",
    "Embedding",
    "RequestCharge",
    "TextProviderHealth",
    "admin_router",
    "assistant_action_router",
    "assistant_router",
    "assistant_stream_router",
    "policy_row",
    "router",
]
