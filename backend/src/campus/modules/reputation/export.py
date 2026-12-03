"""Reviews written by the account or published about it."""

from typing import Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict
from sqlalchemy import and_, or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import lazyload, selectinload

from campus.core.data_export import register_export_section
from campus.core.web import Instant
from campus.modules.reputation.models import Review


class ReviewRecord(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    listing_id: UUID
    interaction_id: UUID | None
    kind: str
    rating: int
    text: str | None
    created_at: Instant
    published_at: Instant | None


class AccountReview(ReviewRecord):
    direction: Literal["written", "received"]
    tags: list[str]
    own_reply: str | None


@register_export_section("reviews", list[AccountReview])
async def export_reviews(session: AsyncSession, user_id: UUID) -> list[AccountReview]:
    rows = await session.scalars(
        select(Review)
        .options(lazyload("*"), selectinload(Review.tags), selectinload(Review.reply))
        .where(
            or_(
                Review.author_id == user_id,
                and_(
                    Review.subject_id == user_id,
                    Review.published_at.is_not(None),
                    Review.hidden_at.is_(None),
                ),
            )
        )
        .order_by(Review.id)
    )
    return [
        AccountReview(
            **ReviewRecord.model_validate(row).model_dump(),
            direction="written" if row.author_id == user_id else "received",
            tags=sorted(tag.tag for tag in row.tags),
            own_reply=(
                row.reply.text
                if row.reply is not None and row.reply.author_id == user_id
                else None
            ),
        )
        for row in rows
    ]
