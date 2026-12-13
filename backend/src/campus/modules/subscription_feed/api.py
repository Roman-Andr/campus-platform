"""Ordinary read-only feed of new listings and followed page publications."""

from typing import Literal
from uuid import UUID

from fastapi import Request, Response

from campus.core.config import Settings
from campus.core.web import (
    DbSession,
    Page,
    PageQuery,
    Problem,
    ProblemError,
    api_router,
)
from campus.core.web.auth import CurrentUser
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import User
from campus.modules.subscription_feed.cursor import TimelineFilter
from campus.modules.subscription_feed.timeline import (
    TimelineItem,
    current_timeline_target,
    read_timeline,
)

router = api_router(prefix="/subscription-feed", tags=["Subscription feed"])


async def _viewer(session: DbSession, principal: CurrentUser) -> User:
    viewer = await session.get(User, principal.user_id)
    if viewer is None or viewer.anonymized_at is not None:
        raise ProblemError(NOT_FOUND)
    return viewer


@router.get("", responses={400: {"model": Problem}, 404: {"model": Problem}})
async def list_subscription_feed(  # noqa: PLR0913 - route, filters and authorization
    *,
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    page: PageQuery,
    mode: TimelineFilter = TimelineFilter.ALL,
) -> Page[TimelineItem]:
    """Read current eligible cards in reverse chronological order."""
    response.headers["Cache-Control"] = "private, no-store"
    settings: Settings = request.app.state.settings
    return await read_timeline(
        session, await _viewer(session, principal), mode, page, settings=settings
    )


@router.get("/{kind}/{item_id}", responses={404: {"model": Problem}})
async def resolve_subscription_feed_item(
    kind: Literal["listing", "post", "poll"],
    item_id: UUID,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
) -> TimelineItem:
    """Recheck one exact feed card before navigating to its content."""
    response.headers["Cache-Control"] = "private, no-store"
    card = await current_timeline_target(
        session, await _viewer(session, principal), kind, item_id
    )
    if card is None:
        raise ProblemError(NOT_FOUND)
    return card
