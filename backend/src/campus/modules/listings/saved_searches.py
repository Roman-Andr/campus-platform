"""Private saved feed queries and the periodic publication summaries."""

from dataclasses import dataclass
from datetime import datetime
from typing import Annotated
from uuid import UUID, uuid5

from fastapi import Request
from pydantic import BaseModel, StringConstraints
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker
from taskiq import AsyncBroker, Context, TaskiqDepends

from campus.core import clock
from campus.core.config import Settings, get_settings
from campus.core.i18n import N_
from campus.core.tasks import WorkerResources
from campus.core.web import DbSession, Problem, ProblemError, ProblemType, api_router
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import (
    ProfiledUser,
    User,
    active_block,
    lock_affiliation_user,
)
from campus.modules.listings.feed import (
    ListingFeedFilters,
    feed_scope,
    publication_window,
)
from campus.modules.listings.models import Listing, ListingEvent, SavedSearch
from campus.modules.listings.search import lexical_search
from campus.modules.listings.service import listing_access
from campus.modules.notifications import (
    SAVED_SEARCH_MATCHES,
    NotificationEvent,
    effective_settings,
    notify,
    register_validator,
)

router = api_router(prefix="/saved-searches", tags=["saved-searches"])
SEARCH_LIMIT = ProblemType(
    "saved_search_limit", 409, N_("You have reached the saved search limit.")
)
MATCHES_TEXT = N_("There are new listings for your saved search.")
TASK = "campus.listings.check_saved_searches"

SearchName = Annotated[
    str, StringConstraints(strip_whitespace=True, min_length=1, max_length=120)
]


class SavedSearchName(BaseModel):
    name: SearchName


class SavedSearchInput(SavedSearchName):
    filters: ListingFeedFilters


class SavedSearchOutput(SavedSearchInput):
    id: UUID

    @classmethod
    def from_row(cls, row: SavedSearch) -> SavedSearchOutput:
        return cls(
            id=row.id,
            name=row.name,
            filters=ListingFeedFilters.model_validate(row.filters),
        )


class SavedSearchList(BaseModel):
    items: list[SavedSearchOutput]


async def owner_search(
    session: AsyncSession, search_id: UUID, user_id: UUID, *, lock: bool = False
) -> SavedSearch:
    query = select(SavedSearch).where(
        SavedSearch.id == search_id, SavedSearch.user_id == user_id
    )
    row = await session.scalar(query.with_for_update() if lock else query)
    if row is None:
        raise ProblemError(NOT_FOUND)
    return row


@router.post("", status_code=201, responses={409: {"model": Problem}})
async def create_saved_search(
    data: SavedSearchInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> SavedSearchOutput:
    settings: Settings = request.app.state.settings
    await lock_affiliation_user(session, principal.user_id)
    count = await session.scalar(
        select(func.count())
        .select_from(SavedSearch)
        .where(SavedSearch.user_id == principal.user_id)
    )
    if count is not None and count >= settings.saved_search_limit:
        raise ProblemError(SEARCH_LIMIT)
    row = SavedSearch(
        user_id=principal.user_id,
        name=data.name,
        filters=data.filters.model_dump(mode="json"),
        member_only=principal.member_only,
        last_checked_at=clock.now(),
    )
    session.add(row)
    await session.flush()
    return SavedSearchOutput.from_row(row)


@router.get("")
async def list_saved_searches(
    session: DbSession, principal: ProfiledUser
) -> SavedSearchList:
    rows = await session.scalars(
        select(SavedSearch)
        .where(SavedSearch.user_id == principal.user_id)
        .order_by(SavedSearch.created_at, SavedSearch.id)
    )
    return SavedSearchList(items=[SavedSearchOutput.from_row(row) for row in rows])


@router.get("/{search_id}")
async def get_saved_search(
    search_id: UUID, session: DbSession, principal: ProfiledUser
) -> SavedSearchOutput:
    row = await owner_search(session, search_id, principal.user_id)
    return SavedSearchOutput.from_row(row)


@router.patch("/{search_id}")
async def rename_saved_search(
    search_id: UUID, data: SavedSearchName, session: DbSession, principal: ProfiledUser
) -> SavedSearchOutput:
    row = await owner_search(session, search_id, principal.user_id, lock=True)
    row.name = data.name
    return SavedSearchOutput.from_row(row)


@router.delete("/{search_id}", status_code=204)
async def delete_saved_search(
    search_id: UUID, session: DbSession, principal: ProfiledUser
) -> None:
    row = await owner_search(session, search_id, principal.user_id, lock=True)
    await session.delete(row)


async def can_notify(session: AsyncSession, user: User, settings: Settings) -> bool:
    if (
        user.anonymized_at is not None
        or user.deletion_due_at is not None
        or not user.profile_complete
        or await active_block(session, user.id) is not None
    ):
        return False
    preferences = await effective_settings(session, user.id, settings)
    return SAVED_SEARCH_MATCHES not in preferences.disabled_types


@dataclass(frozen=True)
class PublicationWindow:
    start: datetime
    end: datetime


async def has_new_matches(
    session: AsyncSession, row: SavedSearch, user: User, window: PublicationWindow
) -> bool:
    filters = ListingFeedFilters.model_validate(row.filters)
    access = await listing_access(session, user, member_only=row.member_only)
    query = feed_scope(user, access, filters, clock.now()).where(
        Listing.id.in_(
            select(ListingEvent.listing_id).where(
                ListingEvent.action == "published",
                ListingEvent.created_at >= window.start,
                ListingEvent.created_at < window.end,
            )
        )
    )
    if filters.q is not None:
        query, match, _ = lexical_search(query, filters.q.strip())
        query = query.where(match)
    return bool(await session.scalar(select(query.exists())))


async def check_saved_searches(
    sessions: async_sessionmaker[AsyncSession], settings: Settings
) -> None:
    # Take a cutoff after previous publishers committed and before new ones
    # can write. Release the lock before matching so scans never block writes.
    async with sessions.begin() as session:
        await session.execute(select(func.pg_advisory_xact_lock(publication_window())))
        until = clock.now()
    due_before = until - settings.saved_search_interval
    while True:
        async with sessions.begin() as session:
            rows = list(
                await session.scalars(
                    select(SavedSearch)
                    .where(SavedSearch.last_checked_at <= due_before)
                    .order_by(SavedSearch.last_checked_at, SavedSearch.id)
                    .limit(settings.job_batch_size)
                    .with_for_update(skip_locked=True)
                )
            )
            for row in rows:
                user = await session.get_one(User, row.user_id)
                window = PublicationWindow(row.last_checked_at, until)
                if await can_notify(session, user, settings) and await has_new_matches(
                    session, row, user, window
                ):
                    notify(
                        session,
                        {user.id},
                        SAVED_SEARCH_MATCHES,
                        {
                            "saved_search_id": str(row.id),
                            "published_from": window.start.isoformat(),
                            "published_before": window.end.isoformat(),
                        },
                        MATCHES_TEXT,
                        event_id=uuid5(row.id, until.isoformat()),
                    )
                row.last_checked_at = until
            if len(rows) < settings.job_batch_size:
                return


@register_validator(SAVED_SEARCH_MATCHES)
async def search_still_subscribed(
    session: AsyncSession, event: NotificationEvent
) -> bool:
    (user_id,) = event.recipients
    search_id = UUID(str(event.params["saved_search_id"]))
    window = PublicationWindow(
        datetime.fromisoformat(event.params["published_from"]),
        datetime.fromisoformat(event.params["published_before"]),
    )
    result = await session.execute(
        select(SavedSearch, User)
        .join(User, User.id == SavedSearch.user_id)
        .where(SavedSearch.id == search_id, User.id == user_id)
    )
    pair = result.one_or_none()
    if pair is None:
        return False
    row, user = pair
    return await can_notify(session, user, get_settings()) and await has_new_matches(
        session, row, user, window
    )


async def _check_task(context: Annotated[Context, TaskiqDepends()]) -> None:
    resources: WorkerResources = context.state.resources
    await check_saved_searches(resources.sessions, resources.settings)


def register_saved_search_schedule(broker: AsyncBroker, settings: Settings) -> None:
    broker.register_task(
        _check_task,
        TASK,
        schedule=[{"cron": settings.deadlines_cron, "schedule_id": TASK}],
    )
