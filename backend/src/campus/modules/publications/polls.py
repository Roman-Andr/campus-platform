"""Poll definitions, eligibility and ballots attached to page publications."""

from typing import Self
from uuid import UUID, uuid4

from pydantic import BaseModel, ConfigDict
from sqlalchemy import func, null, select, update
from sqlalchemy.dialects.postgresql import array
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.anonymization import AccountAnonymized, on_account_anonymized
from campus.core.config import Settings
from campus.core.web import Instant, ProblemError
from campus.core.web.pagination import Page as CursorPage
from campus.core.web.pagination import PageParams, paginate
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import (
    AreaKind,
    PermissionContext,
    User,
    blocked_between,
    confirmed_areas,
)
from campus.modules.publications.lifecycle import clean
from campus.modules.publications.models import (
    Page,
    PageKind,
    Poll,
    PollVote,
    PostStatus,
    Publication,
)
from campus.modules.publications.subscriptions import is_page_subscriber
from campus.modules.publications.tagging import CONFLICT


class PollInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    options: list[str]
    anonymous: bool = False
    multiple: bool = False
    allow_changes: bool = False
    ends_at: Instant | None = None

    @classmethod
    def from_poll(cls, poll: Poll) -> Self:
        return cls(
            options=[option["label"] for option in poll.options],
            anonymous=poll.anonymous,
            multiple=poll.multiple,
            allow_changes=poll.allow_changes,
            ends_at=poll.ends_at,
        )


class PollVoteInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    option_ids: list[UUID]


class PollOptionResult(BaseModel):
    id: UUID
    label: str
    votes: int


class PollResult(BaseModel):
    options: list[PollOptionResult]
    anonymous: bool
    multiple: bool
    allow_changes: bool
    ends_at: Instant | None
    expired: bool
    total_votes: int
    my_option_ids: list[UUID]
    can_vote: bool


async def can_vote_on_page(
    session: AsyncSession, page: Page, actor: PermissionContext
) -> bool:
    if actor.account_type not in ("student", "employee"):
        return False
    if page.kind == PageKind.PERSONAL and (
        page.deleted_at is not None
        or page.owner_id is None
        or await blocked_between(session, actor.user_id, page.owner_id)
    ):
        return False
    if page.kind in (PageKind.CLUB, PageKind.PERSONAL):
        return await is_page_subscriber(session, page.id, actor.user_id)
    if actor.account_type != "student":
        return False
    user = await session.get_one(User, actor.user_id)
    areas = await confirmed_areas(session, user)
    if page.kind == PageKind.DORMITORY:
        return areas.get(AreaKind.DORMITORY) == page.dormitory_id
    return areas.get(AreaKind.FACULTY) == page.faculty_id


async def get_poll(session: AsyncSession, post: Publication) -> Poll:
    poll = await session.get(Poll, post.id) if post.kind == "poll" else None
    if poll is None:
        raise ProblemError(NOT_FOUND)
    return poll


async def write_poll(  # noqa: PLR0913 - definition and publication update context
    session: AsyncSession,
    post: Publication,
    data: PollInput,
    question: str,
    settings: Settings,
    *,
    create: bool,
) -> PollInput | None:
    """Save a definition under the same publication lock as casting votes."""
    poll = None if create else await get_poll(session, post)
    previous = PollInput.from_poll(poll) if poll else None
    labels = [
        clean(label, settings.poll_option_max_length, required=True)
        for label in data.options
    ]
    data = data.model_copy(update={"options": labels})
    if previous == data and post.body == question:
        return None
    if (
        not settings.poll_min_options <= len(labels) <= settings.poll_max_options
        or len({label.casefold() for label in labels}) != len(labels)
        or (
            data.ends_at is not None
            and data.ends_at <= clock.now()
            and (previous is None or data.ends_at != previous.ends_at)
        )
    ):
        raise ProblemError(CONFLICT)
    if poll is None:
        poll = Poll(publication_id=post.id)
        session.add(poll)
    elif await session.scalar(
        select(PollVote.id).where(PollVote.poll_id == post.id).limit(1)
    ):
        raise ProblemError(CONFLICT)

    if previous is None or previous.options != labels:
        poll.options = [{"id": str(uuid4()), "label": label} for label in labels]
    poll.anonymous = data.anonymous
    poll.multiple = data.multiple
    poll.allow_changes = data.allow_changes
    poll.ends_at = data.ends_at
    return previous


def expired(poll: Poll) -> bool:
    return poll.ends_at is not None and poll.ends_at <= clock.now()


async def cast_vote(
    session: AsyncSession,
    post: Publication,
    poll: Poll,
    user_id: UUID,
    data: PollVoteInput,
) -> None:
    if post.status != PostStatus.PUBLISHED or expired(poll):
        raise ProblemError(CONFLICT)
    options = set(data.option_ids)
    if (
        not options
        or len(options) != len(data.option_ids)
        or (not poll.multiple and len(options) != 1)
        or not options.issubset(UUID(option["id"]) for option in poll.options)
    ):
        raise ProblemError(CONFLICT)
    vote = await session.scalar(
        select(PollVote).where(PollVote.poll_id == post.id, PollVote.user_id == user_id)
    )
    if vote is None:
        session.add(
            PollVote(poll_id=post.id, user_id=user_id, option_ids=sorted(options))
        )
    elif not poll.allow_changes:
        raise ProblemError(CONFLICT)
    else:
        vote.option_ids = sorted(options)


async def poll_result(
    session: AsyncSession,
    page: Page,
    post: Publication,
    actor: PermissionContext,
    *,
    evidence: bool,
) -> PollResult:
    poll = await get_poll(session, post)
    ids = [UUID(option["id"]) for option in poll.options]
    own_options = (
        select(PollVote.option_ids)
        .where(PollVote.poll_id == post.id, PollVote.user_id == actor.user_id)
        .correlate(None)
        .scalar_subquery()
    )
    total, counts, own = (
        await session.execute(
            select(
                func.count(),
                array(
                    [
                        func.count().filter(PollVote.option_ids.contains([id_]))
                        for id_ in ids
                    ]
                ),
                null() if evidence else own_options,
            ).where(PollVote.poll_id == post.id)
        )
    ).one()
    ended = expired(poll)
    return PollResult(
        options=[
            PollOptionResult(id=id_, label=option["label"], votes=count)
            for id_, option, count in zip(ids, poll.options, counts, strict=True)
        ],
        anonymous=poll.anonymous,
        multiple=poll.multiple,
        allow_changes=poll.allow_changes,
        ends_at=poll.ends_at,
        expired=ended,
        total_votes=total,
        my_option_ids=own or [],
        can_vote=(
            not evidence
            and post.status == PostStatus.PUBLISHED
            and not ended
            and (not own or poll.allow_changes)
            and await can_vote_on_page(session, page, actor)
        ),
    )


class PollVoter(BaseModel):
    id: UUID
    first_name: str
    last_name: str


async def poll_voters(  # noqa: PLR0913, PLR0917 - page criteria and request context
    session: AsyncSession,
    post: Publication,
    poll: Poll,
    option_id: UUID,
    params: PageParams,
    settings: Settings,
    *,
    user_id: UUID,
) -> CursorPage[PollVoter]:
    if poll.anonymous or all(option["id"] != str(option_id) for option in poll.options):
        raise ProblemError(NOT_FOUND)
    # Enforce public visibility in the ballot query too. A definition can
    # become anonymous between the initial read and the first vote.
    query = (
        select(User)
        .join(PollVote, PollVote.user_id == User.id)
        .join(Poll, Poll.publication_id == PollVote.poll_id)
        .join(Publication, Publication.id == Poll.publication_id)
        .join(Page, Page.id == Publication.page_id)
        .where(
            PollVote.poll_id == post.id,
            PollVote.option_ids.contains([option_id]),
            ~Poll.anonymous,
            (Publication.status == PostStatus.PUBLISHED)
            | (
                (Publication.status == PostStatus.HIDDEN)
                & (Publication.author_id == user_id)
            ),
            Page.deleted_at.is_(None),
            User.anonymized_at.is_(None),
        )
        .order_by(User.id)
    )
    return await paginate(
        session,
        query,
        params,
        PollVoter,
        settings=settings,
        context=f"poll-voters:{user_id}:{post.id}:{option_id}",
    )


@on_account_anonymized
async def anonymize_votes(session: AsyncSession, event: AccountAnonymized) -> None:
    await session.execute(
        update(PollVote).where(PollVote.user_id == event.user_id).values(user_id=None)
    )
