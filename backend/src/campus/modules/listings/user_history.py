"""Interaction metadata for the administrator user card."""

from uuid import UUID

from pydantic import BaseModel
from sqlalchemy import or_, select
from sqlalchemy.engine import Row
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import Bundle

from campus.core.config import Settings
from campus.core.web import Instant, Page, PageParams, paginate
from campus.modules.listings.models import Interaction, InteractionStatus, Listing


class AdminUserInteraction(BaseModel):
    id: UUID
    listing_id: UUID
    listing_type: str
    is_listing_author: bool
    status: InteractionStatus
    stage: str | None
    created_at: Instant


async def admin_user_interactions(
    session: AsyncSession, user_id: UUID, page: PageParams, settings: Settings
) -> Page[AdminUserInteraction]:
    is_author = Listing.author_id == user_id
    summary: Bundle[Row[object]] = Bundle(
        "interaction_summary",
        Interaction.id,
        Interaction.listing_id,
        Listing.kind.label("listing_type"),
        is_author.label("is_listing_author"),
        Interaction.status,
        Interaction.stage,
        Interaction.created_at,
    )
    query = (
        select(summary)
        .select_from(Interaction)
        .join(Listing, Listing.id == Interaction.listing_id)
        .where(or_(is_author, Interaction.participant_id == user_id))
        .order_by(Interaction.created_at.desc(), Interaction.id.desc())
    )
    return await paginate(
        session,
        query,
        page,
        AdminUserInteraction,
        settings=settings,
        context=f"admin-user-interactions:{user_id}",
    )
