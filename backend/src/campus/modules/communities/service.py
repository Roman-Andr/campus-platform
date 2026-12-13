"""Page permissions and ownership. All membership writes lock the page row."""

from uuid import UUID

from sqlalchemy import case, delete, or_, select, update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import with_expression
from sqlalchemy.orm.interfaces import ORMOption
from sqlalchemy.sql import ColumnElement

from campus.core import clock
from campus.core.anonymization import AccountAnonymized, on_account_anonymized
from campus.core.audit import record_action
from campus.core.config import Settings
from campus.core.student_status import on_student_exit
from campus.core.web import ProblemError
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import (
    FORBIDDEN,
    AccountBlock,
    PermissionContext,
    Role,
    User,
    blocked_between,
)
from campus.modules.publications import (
    CONFLICT,
    Page,
    PageEditor,
    PageKind,
    PageSubscription,
    PostStatus,
)
from campus.modules.publications import Publication as Post


def has_role(actor: PermissionContext, role: Role) -> bool:
    return any(assignment.role == role for assignment in actor.roles)


def own_area(page: Page, actor: PermissionContext) -> bool:
    return page.kind in (PageKind.DORMITORY, PageKind.FACULTY) and any(
        assignment.role == Role.HEADMAN
        and assignment.dormitory_id == page.dormitory_id
        and assignment.faculty_id == page.faculty_id
        for assignment in actor.roles
    )


def can_edit_personal_page(page: Page, actor: PermissionContext) -> bool:
    return (
        page.kind == PageKind.PERSONAL
        and page.owner_id == actor.user_id
        and actor.account_type in ("student", "employee")
        and page.deleted_at is None
    )


async def can_edit(session: AsyncSession, page: Page, actor: PermissionContext) -> bool:
    if page.kind == PageKind.CLUB:
        return page.owner_id == actor.user_id or (
            await session.get(PageEditor, (page.id, actor.user_id)) is not None
        )
    if page.kind == PageKind.PERSONAL:
        return can_edit_personal_page(page, actor)
    return own_area(page, actor) or has_role(actor, Role.ADMINISTRATOR)


async def get_page(session: AsyncSession, page_id: UUID, *, lock: bool = False) -> Page:
    """Community-only operations cannot address personal pages."""
    page = await moderation_page(session, page_id, lock=lock)
    if page.kind == PageKind.PERSONAL:
        raise ProblemError(NOT_FOUND)
    return page


async def reader_page(
    session: AsyncSession, page_id: UUID, viewer_id: UUID, *, lock: bool = False
) -> Page:
    page = await moderation_page(session, page_id, lock=lock)
    if page.kind == PageKind.PERSONAL and (
        page.owner_id is None
        or await blocked_between(session, viewer_id, page.owner_id)
    ):
        raise ProblemError(NOT_FOUND)
    return page


def current_page_name() -> ORMOption:
    owner_name = (
        select(User.first_name + " " + User.last_name)
        .where(User.id == Page.owner_id)
        .correlate(Page)
        .scalar_subquery()
    )
    return with_expression(
        Page.name, case((Page.kind == PageKind.PERSONAL, owner_name), else_=Page.name)
    )


async def moderation_page(
    session: AsyncSession, page_id: UUID, *, lock: bool = False
) -> Page:
    query = (
        select(Page)
        .options(current_page_name())
        .where(Page.id == page_id)
        .execution_options(populate_existing=True)
    )
    page = await session.scalar(query.with_for_update() if lock else query)
    if page is None or page.deleted_at is not None:
        raise ProblemError(NOT_FOUND)
    return page


def eligible_students() -> tuple[ColumnElement[bool], ...]:
    permanent_block = (
        select(AccountBlock.id)
        .where(
            AccountBlock.user_id == User.id,
            AccountBlock.ends_at.is_(None),
            AccountBlock.lifted_at.is_(None),
        )
        .exists()
    )
    return (
        User.account_type == "student",
        User.anonymized_at.is_(None),
        ~permanent_block,
    )


async def lock_candidate(session: AsyncSession, user_id: UUID) -> None:
    # Lock the candidate first, in the same order as account exit events.
    await session.scalar(
        select(User.id).where(User.id == user_id).with_for_update(key_share=True)
    )
    user = await session.scalar(
        select(User.id).where(User.id == user_id, *eligible_students())
    )
    if user is None:
        raise ProblemError(CONFLICT)


def require_club(page: Page) -> None:
    if page.kind != PageKind.CLUB:
        raise ProblemError(CONFLICT)


async def assign_editor(
    session: AsyncSession, page: Page, user_id: UUID, settings: Settings
) -> None:
    if user_id == page.owner_id or (
        await session.get(PageEditor, (page.id, user_id)) is not None
    ):
        raise ProblemError(CONFLICT)
    editors = await session.scalars(
        select(PageEditor.user_id).where(PageEditor.page_id == page.id)
    )
    if len(editors.all()) >= settings.club_coeditor_limit:
        raise ProblemError(CONFLICT)
    session.add(PageEditor(page_id=page.id, user_id=user_id))


async def remove_editor(session: AsyncSession, page: Page, user_id: UUID) -> None:
    editor = await session.get(PageEditor, (page.id, user_id))
    if editor is None:
        raise ProblemError(NOT_FOUND)
    await session.delete(editor)
    if page.transfer_to_id == user_id:
        page.transfer_to_id = None


async def set_owner(
    session: AsyncSession, page: Page, user_id: UUID | None, actor_id: UUID | None
) -> None:
    previous = page.owner_id
    await session.execute(
        delete(PageEditor).where(
            PageEditor.page_id == page.id, PageEditor.user_id == user_id
        )
    )
    page.owner_id = user_id
    page.frozen = user_id is None
    page.transfer_to_id = None
    await record_action(
        session,
        actor_id=actor_id,
        action="community.club.transfer",
        object_type="community_page",
        object_id=page.id,
        before={"owner_id": previous},
        after={"owner_id": user_id, "frozen": page.frozen},
    )


@on_student_exit
async def remove_student(session: AsyncSession, user_id: UUID) -> None:
    await session.flush()
    edited = select(PageEditor.page_id).where(PageEditor.user_id == user_id)
    pages = await session.scalars(
        select(Page)
        .where(
            Page.kind == PageKind.CLUB,
            Page.deleted_at.is_(None),
            or_(
                Page.owner_id == user_id,
                Page.transfer_to_id == user_id,
                Page.id.in_(edited),
            ),
        )
        .order_by(Page.id)
        .with_for_update()
    )
    for page in pages:
        if page.transfer_to_id == user_id:
            page.transfer_to_id = None
        if page.owner_id == user_id:
            successor = await session.scalar(
                select(PageEditor.user_id)
                .join(User, User.id == PageEditor.user_id)
                .where(PageEditor.page_id == page.id, *eligible_students())
                .order_by(PageEditor.assigned_at, PageEditor.user_id)
                .limit(1)
            )
            await set_owner(session, page, successor, None)
        await session.execute(
            delete(PageEditor).where(
                PageEditor.page_id == page.id, PageEditor.user_id == user_id
            )
        )


@on_account_anonymized
async def remove_personal_page(session: AsyncSession, event: AccountAnonymized) -> None:
    page = await session.scalar(
        select(Page)
        .where(Page.kind == PageKind.PERSONAL, Page.owner_id == event.user_id)
        .with_for_update()
    )
    if page is not None:
        page.name = ""
        await remove_page(session, page)


async def remove_page(session: AsyncSession, page: Page) -> None:
    now = clock.now()
    page.deleted_at = now
    page.transfer_to_id = None
    await session.execute(
        delete(PageSubscription).where(PageSubscription.page_id == page.id)
    )
    await session.execute(
        update(Post)
        .where(Post.page_id == page.id, Post.status != PostStatus.DELETED)
        .values(
            status=PostStatus.DELETED,
            hide_source=None,
            deleted_at=now,
            pinned_until=None,
            moderation_decision_id=None,
        )
    )


async def get_post(session: AsyncSession, post_id: UUID, *, lock: bool = False) -> Post:
    post = await session.get(
        Post, post_id, with_for_update=lock, populate_existing=lock
    )
    if post is None or post.kind not in ("post", "poll"):
        raise ProblemError(NOT_FOUND)
    return post


async def require_post_editor(
    session: AsyncSession, page: Page, post: Post, actor: PermissionContext
) -> None:
    if (
        page.kind == PageKind.PERSONAL or post.author_id != actor.user_id
    ) and not await can_edit(session, page, actor):
        raise ProblemError(FORBIDDEN)
