"""Shared discovery filters and visibility for the feed and saved searches."""

from datetime import datetime
from enum import StrEnum
from uuid import UUID

from pydantic import BaseModel, Field
from sqlalchemy import ColumnElement, Select, and_, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.modules.identity import Block, User
from campus.modules.listings.embedding_models import open_listing
from campus.modules.listings.models import Listing, Visibility
from campus.modules.listings.service import ListingAccess

MAX_SEARCH_LENGTH = 500


def publication_window() -> ColumnElement[int]:
    return func.hashtextextended("listing-publication-window", 0)


async def lock_publication_window(session: AsyncSession) -> None:
    """Keep a publication timestamp from crossing the digest's committed cutoff."""
    await session.execute(
        select(func.pg_advisory_xact_lock_shared(publication_window()))
    )


class ListingCatalog(StrEnum):
    """Available groups of listing kinds in discovery."""

    ITEMS = "items"


class ListingFeedFilters(BaseModel):
    area: Visibility = Visibility.CITY
    kind: str | None = None
    catalog: ListingCatalog | None = None
    category_id: UUID | None = None
    dormitory_id: UUID | None = None
    q: str | None = Field(default=None, max_length=MAX_SEARCH_LENGTH)


def unblocked_listing(user_id: UUID) -> ColumnElement[bool]:
    return and_(
        Listing.author_id.not_in(
            select(Block.blocked_id).where(Block.blocker_id == user_id)
        ),
        Listing.author_id.not_in(
            select(Block.blocker_id).where(Block.blocked_id == user_id)
        ),
    )


def feed_scope(
    user: User, access: ListingAccess, filters: ListingFeedFilters, snapshot: datetime
) -> Select[tuple[Listing]]:
    query = select(Listing).where(
        access.feed_scope(user),
        open_listing(snapshot),
        Listing.created_at <= snapshot,
        unblocked_listing(user.id),
    )
    if filters.area != Visibility.CITY:
        query = query.where(
            Listing.visibility.in_([filters.area, Visibility.UNIVERSITY])
        )
    if filters.catalog is ListingCatalog.ITEMS:
        query = query.where(Listing.kind.in_(("giveaway", "exchange", "loan")))
    if filters.kind is not None:
        query = query.where(Listing.kind == filters.kind)
    if filters.category_id is not None:
        query = query.where(Listing.category_id == filters.category_id)
    if filters.dormitory_id is not None:
        # City/faculty listings retain the author's dormitory as filter metadata.
        query = query.where(
            or_(
                Listing.dormitory_id == filters.dormitory_id,
                and_(
                    Listing.dormitory_id.is_(None),
                    Listing.author_dormitory_id == filters.dormitory_id,
                ),
            )
        )
    return query
