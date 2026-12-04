"""Subscription membership shared by page features."""

from uuid import UUID

from sqlalchemy.ext.asyncio import AsyncSession

from campus.modules.publications.models import PageSubscription


async def is_page_subscriber(
    session: AsyncSession, page_id: UUID, user_id: UUID
) -> bool:
    """Check subscription membership after the caller authorizes page access."""
    return await session.get(PageSubscription, (page_id, user_id)) is not None
