"""User comments on community and personal page publications."""

from typing import Annotated
from uuid import UUID

from fastapi import Depends, Query, Response
from pydantic import ValidationError
from sqlalchemy import false, or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import aliased
from sqlalchemy.sql.expression import Exists

from campus.core.audit import record_action
from campus.core.web import (
    DbSession,
    Problem,
    ProblemError,
    api_router,
    replayed_response,
)
from campus.core.web.problems import NOT_FOUND
from campus.modules.communities.service import (
    can_edit_personal_page,
    get_post,
    has_role,
    reader_page,
)
from campus.modules.communities.subscriptions import (
    can_comment_on_page,
    can_view_page_content,
    page_content_visible,
)
from campus.modules.identity import (
    FORBIDDEN,
    Permissions,
    ProfiledUser,
    Role,
    RoleAssignment,
    User,
    active_account_block_exists,
)
from campus.modules.publications import (
    CONFLICT,
    CommentInput,
    CommentList,
    CommentOutput,
    CommunitySettings,
    Page,
    PageKind,
    PostStatus,
    Publication,
    PublicationComment,
    ReplyInput,
    add_comment,
    clean,
    comment_output,
    delete_comment,
    get_comment,
    read_thread_comments,
    revise_comment,
)

router = api_router(prefix="/{page_id}/posts/{post_id}/comments")
Offset = Annotated[int, Query(ge=0)]
Limit = Annotated[int, Query(ge=1, le=100)]
_EDITOR_HIDE_SOURCE = "editor"


class PageCommentList(CommentList):
    can_comment: bool
    next_offset: int | None


async def read_thread(
    session: AsyncSession,
    actor: Permissions,
    page_id: UUID,
    post_id: UUID,
    *,
    lock: bool = False,
) -> tuple[Page, Publication]:
    if lock:
        # Account, page, publication: compatible with account anonymization.
        viewer = await session.get(
            User, actor.user_id, with_for_update={"read": True}, populate_existing=True
        )
        if (
            viewer is None
            or viewer.anonymized_at is not None
            or viewer.account_type != actor.account_type
        ):
            raise ProblemError(FORBIDDEN)
    page = await reader_page(session, page_id, actor.user_id, lock=lock)
    if not await can_view_page_content(session, page.id, actor):
        raise ProblemError(FORBIDDEN)
    post = await get_post(session, post_id, lock=lock)
    if post.page_id != page.id or post.status != PostStatus.PUBLISHED:
        raise ProblemError(NOT_FOUND)
    if lock and not await session.scalar(
        select(visible_thread(page.id, post.id, actor))
    ):
        raise ProblemError(NOT_FOUND)
    return page, post


def visible_thread(page_id: UUID, post_id: UUID, actor: Permissions) -> Exists:
    """Gate discussion rows against the page audience in the same read."""
    owner = aliased(User)
    administrator = (
        select(RoleAssignment.id)
        .where(
            RoleAssignment.user_id == User.id, RoleAssignment.role == Role.ADMINISTRATOR
        )
        .exists()
        if has_role(actor, Role.ADMINISTRATOR)
        else false()
    )
    return (
        select(Publication.id)
        .select_from(Publication)
        .join(Page, Page.id == Publication.page_id)
        .join(User, User.id == actor.user_id)
        .outerjoin(owner, owner.id == Page.owner_id)
        .where(
            Publication.id == post_id,
            Publication.status == PostStatus.PUBLISHED,
            Publication.kind.in_(("post", "poll")),
            Page.id == page_id,
            Page.deleted_at.is_(None),
            User.anonymized_at.is_(None),
            User.account_type == actor.account_type,
            ~active_account_block_exists(User.id),
            or_(
                Page.kind != PageKind.PERSONAL,
                owner.id.is_not(None) & owner.anonymized_at.is_(None),
            ),
            page_content_visible(administrator),
        )
        .correlate(None)
        .exists()
    )


async def check_creation(
    session: AsyncSession, actor: Permissions, page: Page, post: Publication
) -> None:
    if post.closed:
        raise ProblemError(CONFLICT)
    if not await can_comment_on_page(session, page, post, actor):
        raise ProblemError(FORBIDDEN)


async def owned_comment(
    session: AsyncSession, actor: Permissions, post: Publication, comment_id: UUID
) -> PublicationComment:
    comment = await get_comment(session, comment_id, lock=True)
    if comment.publication_id != post.id or (
        comment.status != PostStatus.PUBLISHED and comment.author_id != actor.user_id
    ):
        raise ProblemError(NOT_FOUND)
    if comment.author_id != actor.user_id:
        raise ProblemError(FORBIDDEN)
    return comment


async def project_owned_comment(
    session: AsyncSession,
    comment: PublicationComment,
    *,
    can_hide: bool,
) -> CommentOutput:
    parent = (
        await session.get(PublicationComment, comment.parent_id)
        if comment.parent_id is not None
        else None
    )
    quote = (
        parent.body
        if parent is not None
        and parent.publication_id == comment.publication_id
        and parent.status == PostStatus.PUBLISHED
        else None
    )
    return comment_output(
        comment,
        await session.get(User, comment.author_id),
        quote,
        own=True,
        can_hide=can_hide,
    )


def saved_comment(body: bytes | memoryview) -> CommentOutput:
    try:
        return CommentOutput.model_validate_json(bytes(body))
    except ValidationError:
        raise ProblemError(NOT_FOUND) from None


async def require_current_projection(
    session: AsyncSession,
    comment: PublicationComment,
    cached: CommentOutput,
    *,
    can_hide: bool,
) -> None:
    if comment.status != PostStatus.PUBLISHED:
        raise ProblemError(NOT_FOUND)
    # Idempotency may not return old body, quote, author or capabilities.
    if cached != await project_owned_comment(session, comment, can_hide=can_hide):
        raise ProblemError(CONFLICT)


async def creation_access(
    page_id: UUID, post_id: UUID, session: DbSession, actor: Permissions
) -> tuple[Publication, bool]:
    page, post = await read_thread(session, actor, page_id, post_id, lock=True)
    can_hide = can_edit_personal_page(page, actor)
    await check_creation(session, actor, page, post)
    if (cached := replayed_response()) is not None:
        original = saved_comment(cached.body)
        comment = await owned_comment(session, actor, post, original.id)
        await require_current_projection(session, comment, original, can_hide=can_hide)
    return post, can_hide


async def edit_access(
    page_id: UUID,
    post_id: UUID,
    comment_id: UUID,
    session: DbSession,
    actor: Permissions,
) -> tuple[PublicationComment, bool]:
    page, post = await read_thread(session, actor, page_id, post_id, lock=True)
    can_hide = can_edit_personal_page(page, actor)
    comment = await owned_comment(session, actor, post, comment_id)
    if (cached := replayed_response()) is not None:
        await require_current_projection(
            session, comment, saved_comment(cached.body), can_hide=can_hide
        )
    return comment, can_hide


async def delete_access(
    page_id: UUID,
    post_id: UUID,
    comment_id: UUID,
    session: DbSession,
    actor: Permissions,
) -> PublicationComment:
    _, post = await read_thread(session, actor, page_id, post_id, lock=True)
    return await owned_comment(session, actor, post, comment_id)


@router.get("")
async def list_page_comments(  # noqa: PLR0913, PLR0917 - path, request and pagination
    page_id: UUID,
    post_id: UUID,
    session: DbSession,
    actor: Permissions,
    response: Response,
    offset: Offset = 0,
    limit: Limit = 50,
) -> PageCommentList:
    response.headers["Cache-Control"] = "private, no-store"
    page, post = await read_thread(session, actor, page_id, post_id)
    items = await read_thread_comments(
        session,
        post.id,
        viewer_id=actor.user_id,
        can_hide=can_edit_personal_page(page, actor),
        offset=offset,
        limit=limit + 1,
        visible=visible_thread(page.id, post.id, actor),
    )
    if not items and not await session.scalar(
        select(visible_thread(page.id, post.id, actor))
    ):
        # A concurrent audience change may have denied the actual read.
        raise ProblemError(NOT_FOUND)
    viewer = await session.get(User, actor.user_id, populate_existing=True)
    return PageCommentList(
        items=items[:limit],
        can_comment=(
            viewer is not None
            and viewer.profile_complete
            and await can_comment_on_page(session, page, post, actor)
        ),
        next_offset=offset + limit if len(items) > limit else None,
    )


@router.post("", status_code=201, responses={429: {"model": Problem}})
async def create_page_comment(
    data: ReplyInput,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
    _profile: ProfiledUser,
    access: Annotated[tuple[Publication, bool], Depends(creation_access)],
) -> CommentOutput:
    post, can_hide = access
    comment = await add_comment(
        session,
        post,
        actor.user_id,
        clean(data.body, settings.publication_comment_max_length, required=True),
        data.parent_id,
        settings,
    )
    return await project_owned_comment(session, comment, can_hide=can_hide)


@router.put("/{comment_id}")
async def edit_page_comment(
    data: CommentInput,
    session: DbSession,
    settings: CommunitySettings,
    access: Annotated[tuple[PublicationComment, bool], Depends(edit_access)],
) -> CommentOutput:
    comment, can_hide = access
    revise_comment(
        session,
        comment,
        clean(data.body, settings.publication_comment_max_length, required=True),
    )
    return await project_owned_comment(session, comment, can_hide=can_hide)


@router.delete("/{comment_id}", status_code=204)
async def delete_page_comment(
    comment: Annotated[PublicationComment, Depends(delete_access)],
) -> None:
    delete_comment(comment)


async def curation_access(
    page_id: UUID,
    post_id: UUID,
    comment_id: UUID,
    session: DbSession,
    actor: Permissions,
) -> PublicationComment:
    page, post = await read_thread(session, actor, page_id, post_id, lock=True)
    if not can_edit_personal_page(page, actor):
        raise ProblemError(FORBIDDEN)
    comment = await session.scalar(
        select(PublicationComment)
        .where(
            PublicationComment.id == comment_id,
            PublicationComment.publication_id == post.id,
        )
        .with_for_update(of=PublicationComment)
        .execution_options(populate_existing=True)
    )
    if comment is None or comment.moderation_decision_id is not None:
        raise ProblemError(NOT_FOUND)
    curated = (
        comment.status == PostStatus.HIDDEN
        and comment.hide_source == _EDITOR_HIDE_SOURCE
    )
    if not curated and (
        replayed_response() is not None or comment.status != PostStatus.PUBLISHED
    ):
        raise ProblemError(NOT_FOUND)
    return comment


@router.put(
    "/{comment_id}/hide",
    status_code=204,
    response_class=Response,
    responses={404: {"model": Problem}},
)
async def hide_personal_page_comment(
    session: DbSession,
    actor: Permissions,
    comment: Annotated[PublicationComment, Depends(curation_access)],
) -> Response:
    """Hide a comment as the personal page owner, without a moderation case."""
    if comment.status == PostStatus.PUBLISHED:
        comment.status = PostStatus.HIDDEN
        comment.hide_source = _EDITOR_HIDE_SOURCE
        await record_action(
            session,
            actor_id=actor.user_id,
            action="community.comment.hide",
            object_type="publication_comment",
            object_id=comment.id,
            before={"status": PostStatus.PUBLISHED},
            after={"status": PostStatus.HIDDEN, "hide_source": _EDITOR_HIDE_SOURCE},
        )
    return Response(status_code=204, headers={"Cache-Control": "private, no-store"})
