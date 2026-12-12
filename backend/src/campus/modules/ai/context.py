"""A narrow, live projection of the object attached to an assistant draft."""

from enum import StrEnum
from uuid import UUID

from pydantic import BaseModel, ConfigDict
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Locale
from campus.core.web import Instant, Principal, ProblemError
from campus.core.web.problems import NOT_FOUND


class AssistantContextKind(StrEnum):
    LISTING = "listing"
    CLUB = "club"
    BOOKING = "booking"


class AssistantContextRef(BaseModel):
    model_config = ConfigDict(extra="forbid", frozen=True)

    kind: AssistantContextKind
    id: UUID


class AssistantContextPreview(BaseModel):
    target: AssistantContextRef
    title: str
    status: str | None = None
    listing_kind: str | None = None
    starts_at: Instant | None = None
    ends_at: Instant | None = None
    timezone: str | None = None


async def read_assistant_context(
    session: AsyncSession,
    principal: Principal,
    target: AssistantContextRef,
    locale: Locale,
) -> AssistantContextPreview:
    """Resolve only the exact target with ordinary Campus member privileges."""
    match target.kind:
        case AssistantContextKind.LISTING:
            return await _listing(session, principal, target)
        case AssistantContextKind.CLUB:
            return await _club(session, target)
        case AssistantContextKind.BOOKING:
            return await _booking(session, principal.user_id, target, locale)


async def _listing(
    session: AsyncSession, principal: Principal, target: AssistantContextRef
) -> AssistantContextPreview:
    from campus.modules.listings import (  # noqa: PLC0415 - listings uses AI
        ListingStatus,
        readable,
        user_for,
    )

    user = await user_for(session, principal)
    listing = await readable(session, target.id, user, member_only=True)
    if listing.purged_at is not None or listing.status in (
        ListingStatus.HIDDEN,
        ListingStatus.DRAFT,
    ):
        raise ProblemError(NOT_FOUND)
    return AssistantContextPreview(
        target=target,
        title=listing.title,
        status=listing.status,
        listing_kind=listing.kind,
    )


async def _club(
    session: AsyncSession, target: AssistantContextRef
) -> AssistantContextPreview:
    from campus.modules.publications import Page, PageKind  # noqa: PLC0415 - publications uses AI

    # Club page metadata is readable by any signed-in ordinary member.
    # Do not widen this to personal, dormitory or faculty pages.
    label = await session.scalar(
        select(Page.name).where(
            Page.id == target.id,
            Page.kind == PageKind.CLUB,
            Page.deleted_at.is_(None),
        )
    )
    if label is None:
        raise ProblemError(NOT_FOUND)
    return AssistantContextPreview(target=target, title=label)


async def _booking(
    session: AsyncSession, user_id: UUID, target: AssistantContextRef, locale: Locale
) -> AssistantContextPreview:
    from campus.modules.booking import Booking, owned_bookings  # noqa: PLC0415 - domain API cycle

    found = (
        await session.execute(owned_bookings(user_id).where(Booking.id == target.id))
    ).one_or_none()
    if found is None:
        raise ProblemError(NOT_FOUND)
    booking, resource = found
    return AssistantContextPreview(
        target=target,
        title=resource.name_in(locale),
        status="confirmed" if booking.cancelled_at is None else "cancelled",
        starts_at=booking.starts_at,
        ends_at=booking.ends_at,
        timezone=booking.timezone,
    )
