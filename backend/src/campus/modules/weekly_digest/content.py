"""Select a digest and recheck its objects against live visibility."""

from datetime import date, datetime, timedelta
from uuid import UUID

from pydantic import BaseModel
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Settings
from campus.core.web.datetimes import Instant
from campus.modules.identity import AreaKind, User
from campus.modules.listings import (
    Listing,
    ListingFeedFilters,
    PurchaseStage,
    Visibility,
    feed_scope,
    listing_access,
)
from campus.modules.publications import (
    ForumSection,
    PostStatus,
    Publication,
    PublicationComment,
)
from campus.modules.weekly_digest.models import WeeklyDigest

WEEK = timedelta(days=7)


class DigestEntry(BaseModel):
    id: UUID
    title: str
    at: Instant


class DigestTopic(BaseModel):
    id: UUID
    title: str
    replies: int


class DigestContent(BaseModel):
    events: list[DigestEntry]
    purchases: list[DigestEntry]
    topics: list[DigestTopic]

    @property
    def has_items(self) -> bool:
        return bool(self.events or self.purchases or self.topics)


class DigestOutput(DigestContent):
    week_start: date
    timezone: str


async def digest_content(
    session: AsyncSession,
    user: User,
    settings: Settings,
    now: datetime,
    digest: WeeklyDigest | None = None,
) -> DigestContent:
    cutoff = digest.selection_at if digest else now
    access = await listing_access(session, user, member_only=True)
    listings = feed_scope(user, access, ListingFeedFilters(), now).where(
        Listing.visibility != Visibility.UNIVERSITY,
        Listing.created_at <= cutoff,
        Listing.purged_at.is_(None),
    )
    events = (
        listings.where(
            Listing.kind == "event",
            Listing.event_starts_at >= now,
            Listing.event_starts_at < cutoff + WEEK,
        )
        .with_only_columns(Listing.id, Listing.title, Listing.event_starts_at)
        .order_by(Listing.event_starts_at, Listing.id)
    )
    purchases = (
        listings.where(
            Listing.kind == "purchase",
            Listing.purchase_stage == PurchaseStage.COLLECTING,
            Listing.purchase_collection_deadline > now,
        )
        .with_only_columns(
            Listing.id, Listing.title, Listing.purchase_collection_deadline
        )
        .order_by(Listing.purchase_collection_deadline, Listing.id)
    )
    if digest is None:
        events = events.limit(settings.weekly_digest_event_limit)
        purchases = purchases.limit(settings.weekly_digest_purchase_limit)
    else:
        events = events.where(Listing.id.in_(digest.event_ids))
        purchases = purchases.where(Listing.id.in_(digest.purchase_ids))
    return DigestContent(
        events=[
            DigestEntry(id=id_, title=title, at=at)
            for id_, title, at in (await session.execute(events)).tuples()
            if at is not None
        ],
        purchases=[
            DigestEntry(id=id_, title=title, at=at)
            for id_, title, at in (await session.execute(purchases)).tuples()
            if at is not None
        ],
        topics=await digest_topics(
            session, access.areas.get(AreaKind.DORMITORY), settings, cutoff, digest
        ),
    )


async def digest_topics(
    session: AsyncSession,
    dormitory_id: UUID | None,
    settings: Settings,
    cutoff: datetime,
    digest: WeeklyDigest | None,
) -> list[DigestTopic]:
    if dormitory_id is None:
        return []
    replies = func.count(PublicationComment.id)
    topics = (
        select(Publication.id, Publication.title, replies)
        .join(ForumSection, ForumSection.id == Publication.forum_section_id)
        .join(PublicationComment, PublicationComment.publication_id == Publication.id)
        .where(
            ForumSection.dormitory_id == dormitory_id,
            ForumSection.archived.is_(False),
            Publication.kind == "topic",
            Publication.status == PostStatus.PUBLISHED,
            PublicationComment.status == PostStatus.PUBLISHED,
            PublicationComment.created_at >= cutoff - WEEK,
            PublicationComment.created_at < cutoff,
        )
        .group_by(Publication.id)
        .order_by(replies.desc(), Publication.created_at.desc(), Publication.id)
    )
    if digest is None:
        topics = topics.limit(settings.weekly_digest_topic_limit)
    else:
        topics = topics.where(Publication.id.in_(digest.topic_ids))
    return [
        DigestTopic(id=id_, title=title, replies=count)
        for id_, title, count in (await session.execute(topics)).tuples()
        if title is not None
    ]
