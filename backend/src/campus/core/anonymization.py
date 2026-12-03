"""Transactional account anonymization event and module subscriptions."""

from collections.abc import Awaitable, Callable
from dataclasses import dataclass
from uuid import UUID

from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Settings
from campus.core.i18n import N_

DELETED_USER_NAME = N_("Deleted user")


@dataclass(frozen=True)
class AccountAnonymized:
    user_id: UUID
    settings: Settings


type Handler = Callable[[AsyncSession, AccountAnonymized], Awaitable[None]]
_handlers: list[Handler] = []


def on_account_anonymized(handler: Handler) -> Handler:
    _handlers.append(handler)
    return handler


async def dispatch_account_anonymized(
    session: AsyncSession, event: AccountAnonymized
) -> None:
    """Apply handlers in the transaction; external deletes must be retryable."""
    for handler in _handlers:
        await handler(session, event)
