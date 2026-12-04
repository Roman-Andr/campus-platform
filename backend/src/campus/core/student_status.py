"""Transactional notification that an account can no longer edit clubs."""

from collections.abc import Awaitable, Callable
from uuid import UUID

from sqlalchemy.ext.asyncio import AsyncSession

type Handler = Callable[[AsyncSession, UUID], Awaitable[None]]
_handlers: list[Handler] = []


def on_student_exit(handler: Handler) -> Handler:
    _handlers.append(handler)
    return handler


async def student_exited(session: AsyncSession, user_id: UUID) -> None:
    for handler in _handlers:
        await handler(session, user_id)
