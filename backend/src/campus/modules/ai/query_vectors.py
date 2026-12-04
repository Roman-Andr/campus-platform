"""Deadline-bounded embedding calls shared by search endpoints."""

import asyncio
from uuid import UUID

import structlog
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from campus.core.config import Settings
from campus.core.web import ProblemError
from campus.modules.ai.gateway import AiGateway, Embedding

logger = structlog.get_logger(__name__)
_pending_queries: set[asyncio.Task[Embedding]] = set()


def _finish_query(task: asyncio.Task[Embedding]) -> None:
    _pending_queries.discard(task)
    try:
        task.result()
    except asyncio.CancelledError, ProblemError:
        pass
    except Exception:
        logger.exception("search_query_embedding_failed")


async def query_embedding(
    sessions: async_sessionmaker[AsyncSession],
    settings: Settings,
    user_id: UUID,
    q: str,
    model: str,
) -> Embedding | None:
    deadline = asyncio.get_running_loop().time() + settings.ai_embedding_timeout
    call = asyncio.create_task(
        AiGateway(sessions, settings).embed(
            user_id, q, input_type="query", model=model, deadline=deadline
        )
    )
    _pending_queries.add(call)
    call.add_done_callback(_finish_query)
    try:
        done, _ = await asyncio.wait({call}, timeout=settings.ai_embedding_timeout)
        if done:
            return call.result()
    except ProblemError:
        pass
    # An expired gateway deadline prevents new provider work. Keep the task
    # alive to settle any reserved quota without delaying full-text fallback.
    return None
