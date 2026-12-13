"""Bounded chronological read projection over listings and followed pages."""

from datetime import datetime
from typing import Any, Literal
from uuid import UUID

from pydantic import BaseModel
from sqlalchemy import (
    Integer,
    Select,
    String,
    Uuid,
    case,
    func,
    literal,
    or_,
    select,
    union_all,
)
from sqlalchemy import tuple_ as sql_tuple
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import aliased

from campus.core import clock
from campus.core.config import Settings
from campus.core.web import Instant
from campus.core.web.pagination import Page, PageParams
from campus.modules.communities.subscriptions import page_content_visible
from campus.modules.identity import User
from campus.modules.listings.embedding_models import open_listing
from campus.modules.listings.feed import unblocked_listing
from campus.modules.listings.models import Listing
from campus.modules.listings.service import ListingAccess, listing_access
from campus.modules.publications import (
    Page as PublicationPage,
)
from campus.modules.publications import (
    PageKind,
    PageSubscription,
    PostStatus,
    Publication,
)
from campus.modules.subscription_feed.cursor import (
    TimelineFilter,
    TimelinePosition,
    TimelineSource,
    decode_position,
    encode_position,
)

_PREVIEW_LIMIT = 280


type TimelineKind = Literal["listing", "post", "poll"]


class TimelineItem(BaseModel):
    id: UUID
    kind: TimelineKind
    created_at: Instant
    title: str
    excerpt: str
    page_id: UUID | None = None


def _listing_candidates(
    viewer: User, access: ListingAccess, current: datetime, snapshot: datetime
) -> Select[Any]:
    author = aliased(User)
    return (
        select(
            Listing.id.label("id"),
            Listing.created_at.label("created_at"),
            literal(int(TimelineSource.LISTING), type_=Integer).label("source"),
            literal("listing", type_=String).label("kind"),
            Listing.title.label("title"),
            func.left(Listing.description, _PREVIEW_LIMIT).label("excerpt"),
            literal(None, type_=Uuid).cast(Uuid).label("page_id"),
        )
        .select_from(Listing)
        .join(author, author.id == Listing.author_id)
        .where(
            access.feed_scope(viewer),
            open_listing(current),
            Listing.created_at <= snapshot,
            unblocked_listing(viewer.id),
            author.anonymized_at.is_(None),
        )
    )


def _page_candidates(
    viewer: User, access: ListingAccess, snapshot: datetime
) -> Select[Any]:
    owner = aliased(User)
    author = aliased(User)
    return (
        select(
            Publication.id.label("id"),
            Publication.created_at.label("created_at"),
            case(
                (Publication.kind == "poll", int(TimelineSource.POLL)),
                else_=int(TimelineSource.POST),
            ).label("source"),
            Publication.kind.label("kind"),
            case(
                (
                    PublicationPage.kind == PageKind.PERSONAL,
                    owner.first_name + " " + owner.last_name,
                ),
                else_=PublicationPage.name,
            ).label("title"),
            func.left(func.coalesce(Publication.body, ""), _PREVIEW_LIMIT).label(
                "excerpt"
            ),
            PublicationPage.id.label("page_id"),
        )
        .select_from(PageSubscription)
        .join(PublicationPage, PublicationPage.id == PageSubscription.page_id)
        .join(User, User.id == PageSubscription.user_id)
        .join(Publication, Publication.page_id == PublicationPage.id)
        .join(author, author.id == Publication.author_id)
        .outerjoin(owner, owner.id == PublicationPage.owner_id)
        .where(
            PageSubscription.user_id == viewer.id,
            PageSubscription.created_at <= snapshot,
            User.anonymized_at.is_(None),
            PublicationPage.deleted_at.is_(None),
            PublicationPage.inactive.is_(False),
            or_(
                PublicationPage.kind != PageKind.PERSONAL,
                (owner.id.is_not(None)) & owner.anonymized_at.is_(None),
            ),
            page_content_visible(access.administrator),
            Publication.kind.in_(("post", "poll")),
            Publication.status == PostStatus.PUBLISHED,
            Publication.created_at <= snapshot,
            author.anonymized_at.is_(None),
        )
    )


def _bounded(
    candidate: Select[Any], position: TimelinePosition | None, limit: int
) -> Select[Any]:
    columns = candidate.selected_columns
    key = (columns.created_at, columns.id, columns.source)
    if position is not None:
        candidate = candidate.where(
            sql_tuple(*key)
            < sql_tuple(position.created_at, position.id, int(position.source))
        )
    return candidate.order_by(*(key_part.desc() for key_part in key)).limit(limit)


async def read_timeline(
    session: AsyncSession,
    viewer: User,
    mode: TimelineFilter,
    params: PageParams,
    *,
    settings: Settings,
) -> Page[TimelineItem]:
    current = clock.now()
    position = (
        decode_position(settings, viewer.id, mode, params.cursor, now=current)
        if params.cursor is not None
        else None
    )
    snapshot = position.snapshot if position is not None else current
    access = await listing_access(session, viewer)
    limit = params.size + 1
    sources = []
    if mode is not TimelineFilter.PAGES:
        sources.append(
            _bounded(
                _listing_candidates(viewer, access, current, snapshot), position, limit
            )
        )
    if mode is not TimelineFilter.LISTINGS:
        sources.append(
            _bounded(_page_candidates(viewer, access, snapshot), position, limit)
        )
    mixed = (union_all(*sources) if len(sources) > 1 else sources[0]).subquery()
    page = (
        (
            await session.execute(
                select(mixed)
                .order_by(
                    mixed.c.created_at.desc(), mixed.c.id.desc(), mixed.c.source.desc()
                )
                .limit(limit)
            )
        )
        .mappings()
        .all()
    )
    rows = page[: params.size]
    next_page = None
    if len(page) == limit:
        last = rows[-1]
        next_page = encode_position(
            settings,
            viewer.id,
            mode,
            TimelinePosition(
                snapshot, last.created_at, last.id, TimelineSource(last.source)
            ),
        )
    return Page[TimelineItem](
        items=[TimelineItem.model_validate(row) for row in rows], next_page=next_page
    )


async def current_timeline_target(
    session: AsyncSession, viewer: User, kind: TimelineKind, item_id: UUID
) -> TimelineItem | None:
    """Revalidate a clicked card against its exact current source and scope."""
    now = clock.now()
    access = await listing_access(session, viewer)
    if kind == "listing":
        query = _listing_candidates(viewer, access, now, now).where(
            Listing.id == item_id
        )
    else:
        query = _page_candidates(viewer, access, now).where(
            Publication.id == item_id, Publication.kind == kind
        )
    row = (await session.execute(query)).mappings().one_or_none()
    return None if row is None else TimelineItem.model_validate(row)
