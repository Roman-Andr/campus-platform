"""Page subscriptions and the audience of a newly published post."""

from uuid import UUID

from sqlalchemy import delete, func, literal, or_, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.sql import ColumnElement

from campus.core.anonymization import AccountAnonymized, on_account_anonymized
from campus.core.i18n import N_
from campus.core.jobs import JobInfo
from campus.core.outbox import outbox_handlers
from campus.core.web import ProblemError
from campus.core.web.problems import NOT_FOUND
from campus.modules.communities.service import has_role
from campus.modules.identity import (
    FORBIDDEN,
    Affiliation,
    PermissionContext,
    Role,
    RoleAssignment,
    User,
    active_account_block_exists,
    confirmed_area_filters,
    contact_block_exists,
)
from campus.modules.notifications import PAGE_PUBLISHED, notify
from campus.modules.publications import (
    Page,
    PageKind,
    PageSubscription,
    PostStatus,
    Publication,
    is_page_subscriber,
)

FAN_OUT_PAGE_POST = "communities.notify_subscribers"
PAGE_POST_MESSAGE = N_("A page you follow has a new post.")
SUBSCRIBER_ACCOUNT_TYPES = ("student", "employee")


def page_content_visible(
    administrator: bool | ColumnElement[bool],
) -> ColumnElement[bool]:
    """Content access for a query joining the page and its prospective viewer."""
    if isinstance(administrator, bool):
        administrator = literal(administrator)
    affiliation = (
        select(Affiliation.id)
        .where(
            Affiliation.user_id == User.id,
            *confirmed_area_filters(User.dormitory_id, User.faculty_id),
            or_(
                Affiliation.dormitory_id == Page.dormitory_id,
                Affiliation.faculty_id == Page.faculty_id,
            ),
        )
        .correlate(Page, User)
        .exists()
    )
    return or_(
        Page.kind == PageKind.CLUB,
        (Page.kind == PageKind.PERSONAL)
        & ~contact_block_exists(User.id, Page.owner_id),
        Page.kind.in_((PageKind.DORMITORY, PageKind.FACULTY))
        & or_(administrator, (User.account_type == "student") & affiliation),
    )


async def can_view_page_content(
    session: AsyncSession, page_id: UUID, actor: PermissionContext
) -> bool:
    return bool(
        await session.scalar(
            select(page_content_visible(has_role(actor, Role.ADMINISTRATOR)))
            .select_from(Page)
            .join(User, User.id == actor.user_id)
            .where(Page.id == page_id, Page.deleted_at.is_(None))
        )
    )


async def can_comment_on_page(
    session: AsyncSession, page: Page, post: Publication, actor: PermissionContext
) -> bool:
    if (
        actor.account_type not in SUBSCRIBER_ACCOUNT_TYPES
        or post.page_id != page.id
        or post.status != PostStatus.PUBLISHED
        or post.closed
    ):
        return False
    if not await can_view_page_content(session, page.id, actor):
        return False
    return page.comment_policy == "everyone" or (
        page.comment_policy == "subscribers"
        and await is_page_subscriber(session, page.id, actor.user_id)
    )


async def subscription_summaries(
    session: AsyncSession, page_ids: list[UUID], user_id: UUID
) -> dict[UUID, tuple[int, bool]]:
    if not page_ids:
        return {}
    rows = await session.execute(
        select(
            PageSubscription.page_id,
            func.count(),
            func.count().filter(PageSubscription.user_id == user_id),
        )
        .where(PageSubscription.page_id.in_(page_ids))
        .group_by(PageSubscription.page_id)
    )
    return {page_id: (count, bool(matches)) for page_id, count, matches in rows}


async def subscribe(
    session: AsyncSession, page_id: UUID, actor: PermissionContext
) -> None:
    if actor.account_type not in SUBSCRIBER_ACCOUNT_TYPES:
        raise ProblemError(FORBIDDEN)
    # Share the page lock with other subscribers. Publishing and deletion take
    # an exclusive lock so the subscription and publication timestamps agree.
    page = await session.scalar(
        select(Page.kind)
        .where(Page.id == page_id, Page.deleted_at.is_(None))
        .with_for_update(read=True)
    )
    if page is None:
        raise ProblemError(NOT_FOUND)
    if not await can_view_page_content(session, page_id, actor):
        if page == PageKind.PERSONAL:
            raise ProblemError(NOT_FOUND)
        raise ProblemError(FORBIDDEN)
    await session.execute(
        insert(PageSubscription)
        .values(page_id=page_id, user_id=actor.user_id)
        .on_conflict_do_nothing(
            index_elements=[PageSubscription.page_id, PageSubscription.user_id]
        )
    )


async def unsubscribe(session: AsyncSession, page_id: UUID, user_id: UUID) -> None:
    await session.execute(
        delete(PageSubscription).where(
            PageSubscription.page_id == page_id, PageSubscription.user_id == user_id
        )
    )


@on_account_anonymized
async def remove_subscriptions(session: AsyncSession, event: AccountAnonymized) -> None:
    await session.execute(
        delete(PageSubscription).where(PageSubscription.user_id == event.user_id)
    )


@outbox_handlers.register(FAN_OUT_PAGE_POST)
async def notify_page_subscribers(session: AsyncSession, job: JobInfo) -> None:
    post = await session.get(Publication, UUID(job.payload["post_id"]))
    if post is None or post.page_id is None or post.status != PostStatus.PUBLISHED:
        return
    administrator = (
        select(RoleAssignment.id)
        .where(
            RoleAssignment.user_id == User.id, RoleAssignment.role == Role.ADMINISTRATOR
        )
        .exists()
    )
    recipients = set(
        await session.scalars(
            select(PageSubscription.user_id)
            .join(Page, Page.id == PageSubscription.page_id)
            .join(User, User.id == PageSubscription.user_id)
            .where(
                Page.id == post.page_id,
                Page.deleted_at.is_(None),
                PageSubscription.created_at <= post.created_at,
                User.id != post.author_id,
                User.account_type.in_(SUBSCRIBER_ACCOUNT_TYPES),
                User.anonymized_at.is_(None),
                User.deletion_due_at.is_(None),
                ~active_account_block_exists(User.id),
                page_content_visible(administrator),
            )
        )
    )
    if recipients:
        notify(
            session,
            recipients,
            PAGE_PUBLISHED,
            {"page_id": str(post.page_id), "post_id": str(post.id)},
            PAGE_POST_MESSAGE,
            event_id=post.id,
        )
