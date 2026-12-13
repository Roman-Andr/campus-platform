"""Community pages, editorial actions and the panel's staff operations."""

from collections.abc import Sequence
from typing import Annotated, Literal
from uuid import UUID

from fastapi import Depends, Query, Response
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import case, select
from sqlalchemy.dialects.postgresql import insert

from campus.core import clock
from campus.core.audit import record_action
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.outbox import add_message
from campus.core.web import (
    DbSession,
    Instant,
    PageQuery,
    Problem,
    ProblemError,
    api_router,
    replayed_response,
)
from campus.core.web.pagination import Page as CursorPage
from campus.core.web.pagination import paginate
from campus.core.web.problems import NOT_FOUND
from campus.modules.communities.catalog import (
    ClubCard,
    ClubOrder,
    ClubSuggestions,
    club_catalog,
    club_editor,
    suggest_clubs,
)
from campus.modules.communities.media import (
    attach_cover,
    expire_media,
    page_covers,
    photos,
    set_post_photos,
)
from campus.modules.communities.post_comments import router as post_comments_router
from campus.modules.communities.post_reactions import router as reactions_router
from campus.modules.communities.service import (
    assign_editor,
    can_edit,
    current_page_name,
    get_page,
    get_post,
    has_role,
    lock_candidate,
    moderation_page,
    own_area,
    reader_page,
    remove_editor,
    remove_page,
    require_club,
    require_post_editor,
    set_owner,
)
from campus.modules.communities.subscriptions import (
    FAN_OUT_PAGE_POST,
    SUBSCRIBER_ACCOUNT_TYPES,
    can_view_page_content,
    page_content_visible,
    subscribe,
    subscription_summaries,
    unsubscribe,
)
from campus.modules.files import File, PhotoOutput
from campus.modules.identity import (
    FORBIDDEN,
    Permissions,
    ProfiledUser,
    Role,
    User,
    blocked_between,
    require_roles,
)
from campus.modules.listings import ListingStatus, locked
from campus.modules.moderation import (
    CONTENT_REMOVE_ACTION,
    ComplaintCase,
    ComplaintTargetType,
    HideInput,
)
from campus.modules.notifications import notify
from campus.modules.publications import (
    CONFLICT,
    CommunitySettings,
    Page,
    PageEditor,
    PageKind,
    PageSubscription,
    PollInput,
    PollResult,
    PollVoteInput,
    PollVoter,
    PostHideSource,
    PostStatus,
    PublicationVersion,
    can_vote_on_page,
    cast_vote,
    clean,
    get_poll,
    mark_deleted,
    poll_result,
    poll_voters,
    require_club_editor,
    write_poll,
)
from campus.modules.publications import Publication as Post
from campus.modules.university import Dormitory, Faculty

router = api_router(prefix="/community-pages", tags=["Community pages"])
admin_router = api_router(prefix="/community-pages", tags=["Panel community pages"])
router.include_router(post_comments_router)
router.include_router(reactions_router)


ListLimit = Annotated[int, Query(ge=1, le=100)]


class CommunityPageInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    name: str
    description: str = ""
    cover_id: UUID | None = None


class AreaPageInput(CommunityPageInput):
    kind: PageKind
    area_id: UUID


class CommentSettings(BaseModel):
    policy: Literal["everyone", "subscribers", "nobody"]


class CommunityPageOutput(BaseModel):
    comment_policy: str | None = None
    id: UUID
    kind: PageKind
    name: str
    description: str
    area_id: UUID | None
    owner_id: UUID | None
    transfer_to_id: UUID | None
    frozen: bool
    inactive: bool
    can_publish: bool
    can_temporarily_hide: bool
    subscriber_count: int
    subscribed: bool
    can_subscribe: bool
    cover: PhotoOutput | None
    poll_min_options: int | None = None
    poll_max_options: int | None = None
    poll_option_max_length: int | None = None


class PageSubscriptionOutput(BaseModel):
    id: UUID
    name: str


class EditorOutput(BaseModel):
    id: UUID
    name: str
    assigned_at: Instant


class EditorList(BaseModel):
    items: list[EditorOutput]


class CommunityPageList(BaseModel):
    items: list[CommunityPageOutput]


class MemberInput(BaseModel):
    user_id: UUID


class PagePostInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    body: str
    photo_ids: list[UUID] = Field(default_factory=list)
    pinned_until: Instant | None = None
    closed: bool = False
    poll: PollInput | None = None


class PagePostOutput(BaseModel):
    id: UUID
    page_id: UUID
    page_name: str
    body: str
    photos: list[PhotoOutput]
    status: PostStatus
    hide_source: PostHideSource | None
    created_at: Instant
    edited_at: Instant | None
    pinned_until: Instant | None
    closed: bool
    can_edit: bool
    poll: PollResult | None = None


class PagePostList(BaseModel):
    items: list[PagePostOutput]


class PostRevision(BaseModel):
    body: str
    photos: list[PhotoOutput]
    replaced_at: Instant
    poll: PollInput | None = None


class PostEvidence(BaseModel):
    post: PagePostOutput
    versions: list[PostRevision]


class ClubTagInput(BaseModel):
    listing_id: UUID
    tagged: bool = True


async def page_output(
    session: DbSession,
    page: Page,
    actor: Permissions,
    settings: Settings,
) -> CommunityPageOutput:
    return (await page_outputs(session, [page], actor, settings))[0]


async def page_outputs(
    session: DbSession,
    pages: Sequence[Page],
    actor: Permissions,
    settings: Settings,
) -> list[CommunityPageOutput]:
    page_ids = [page.id for page in pages]
    covers = await page_covers(session, page_ids, settings)
    subscriptions = await subscription_summaries(session, page_ids, actor.user_id)
    items = []
    for page in pages:
        subscriber_count, subscribed = subscriptions.get(page.id, (0, False))
        items.append(
            CommunityPageOutput(
                id=page.id,
                kind=PageKind(page.kind),
                name=page.name,
                comment_policy=page.comment_policy
                if page.kind == PageKind.PERSONAL
                else None,
                description=page.description,
                area_id=page.dormitory_id or page.faculty_id,
                owner_id=page.owner_id,
                transfer_to_id=page.transfer_to_id
                if actor.user_id in (page.owner_id, page.transfer_to_id)
                else None,
                frozen=page.frozen,
                inactive=page.inactive,
                can_publish=not page.frozen and await can_edit(session, page, actor),
                can_temporarily_hide=own_area(page, actor),
                subscriber_count=subscriber_count,
                subscribed=subscribed,
                can_subscribe=actor.account_type in SUBSCRIBER_ACCOUNT_TYPES
                and await can_view_page_content(session, page.id, actor),
                cover=covers.get(page.id),
                poll_min_options=settings.poll_min_options,
                poll_max_options=settings.poll_max_options,
                poll_option_max_length=settings.poll_option_max_length,
            )
        )
    return items


async def post_output(  # noqa: PLR0913 - output context
    session: DbSession,
    page: Page,
    post: Post,
    actor: Permissions,
    settings: Settings,
    *,
    editor: bool,
    evidence: bool = False,
) -> PagePostOutput:
    return PagePostOutput(
        id=post.id,
        page_id=page.id,
        page_name=page.name,
        body=post.body or "",
        photos=await photos(session, post.photo_ids, settings),
        status=PostStatus(post.status),
        hide_source=PostHideSource(post.hide_source) if post.hide_source else None,
        created_at=post.created_at,
        edited_at=post.edited_at,
        pinned_until=post.pinned_until
        if post.pinned_until and post.pinned_until > clock.now()
        else None,
        closed=post.closed,
        can_edit=editor
        or (page.kind != PageKind.PERSONAL and post.author_id == actor.user_id),
        poll=await poll_result(session, page, post, actor, evidence=evidence)
        if post.kind == "poll"
        else None,
    )


@router.get("")
async def list_community_pages(  # noqa: PLR0913, PLR0917 - list controls
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
    after: UUID | None = None,
    limit: ListLimit = 50,
    editable_clubs: bool = False,
) -> CommunityPageList:
    return await _list_community_pages(
        session,
        actor,
        settings,
        after=after,
        limit=limit,
        editable_clubs=editable_clubs,
        panel=False,
    )


@admin_router.get("", operation_id="admin_list_community_pages")
async def admin_list_community_pages(  # noqa: PLR0913, PLR0917 - list controls
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
    after: UUID | None = None,
    limit: ListLimit = 50,
    editable_clubs: bool = False,
    inactive: bool | None = None,
) -> CommunityPageList:
    return await _list_community_pages(
        session,
        actor,
        settings,
        after=after,
        limit=limit,
        editable_clubs=editable_clubs,
        panel=True,
        inactive=inactive,
    )


async def _list_community_pages(  # noqa: PLR0913 - list controls
    session: DbSession,
    actor: Permissions,
    settings: Settings,
    *,
    after: UUID | None,
    limit: int,
    editable_clubs: bool,
    panel: bool,
    inactive: bool | None = None,
) -> CommunityPageList:
    query = select(Page).where(
        Page.kind != PageKind.PERSONAL, Page.deleted_at.is_(None)
    )
    if editable_clubs:
        query = query.where(
            Page.kind == PageKind.CLUB,
            ~Page.frozen,
            club_editor(actor.user_id),
        )
    elif not panel:
        query = query.where(~Page.inactive | (Page.transfer_to_id == actor.user_id))
    if inactive is not None:
        query = query.where(Page.inactive == inactive)
    if after is not None:
        query = query.where(Page.id > after)
    pages = await session.scalars(query.order_by(Page.id).limit(limit))
    return CommunityPageList(
        items=await page_outputs(session, pages.all(), actor, settings)
    )


@router.get("/clubs")
async def list_clubs(  # noqa: PLR0913, PLR0917 - list controls
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
    response: Response,
    page: PageQuery,
    q: str = "",
    order_by: ClubOrder = ClubOrder.ACTIVITY,
) -> CursorPage[ClubCard]:
    response.headers["Cache-Control"] = "private, no-store"
    search = clean(q, settings.listing_description_max_length)
    return await club_catalog(session, actor.user_id, settings, page, search, order_by)


@router.get("/clubs/suggestions")
async def list_club_suggestions(
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
    response: Response,
    _profile: ProfiledUser,
    name: str,
) -> ClubSuggestions:
    response.headers["Cache-Control"] = "private, no-store"
    if actor.account_type != "student":
        raise ProblemError(FORBIDDEN)
    return await suggest_clubs(
        session, actor.user_id, clean(name, settings.listing_title_max_length), settings
    )


async def personal_page_access(
    owner_id: UUID, session: DbSession, actor: Permissions
) -> Page | None:
    # Dependencies run even when ApiRoute serves a saved response. Serialize
    # first opens and replays with owner anonymization.
    owner = await session.get(
        User, owner_id, with_for_update=True, populate_existing=True
    )
    if (
        owner is None
        or owner.anonymized_at is not None
        or await blocked_between(session, actor.user_id, owner_id)
    ):
        raise ProblemError(NOT_FOUND)
    page_id = await session.scalar(
        select(Page.id).where(Page.kind == PageKind.PERSONAL, Page.owner_id == owner_id)
    )
    if page_id is not None:
        return await moderation_page(session, page_id)
    if replayed_response() is not None:
        raise ProblemError(NOT_FOUND)
    return None


@router.put("/personal/{owner_id}")
async def open_personal_page(
    owner_id: UUID,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
    page: Annotated[Page | None, Depends(personal_page_access)],
) -> CommunityPageOutput:
    if page is None:
        page = Page(kind=PageKind.PERSONAL, owner_id=owner_id, name="", description="")
        session.add(page)
        await session.flush()
        page = await moderation_page(session, page.id)
    return await page_output(session, page, actor, settings)


@router.put("/{page_id}/comments", status_code=204)
async def set_page_comments(
    page_id: UUID, data: CommentSettings, session: DbSession, actor: Permissions
) -> None:
    page = await reader_page(session, page_id, actor.user_id, lock=True)
    if page.kind != PageKind.PERSONAL or not await can_edit(session, page, actor):
        raise ProblemError(FORBIDDEN)
    page.comment_policy = data.policy


@router.get("/subscriptions")
async def list_page_subscriptions(
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
    params: PageQuery,
) -> CursorPage[PageSubscriptionOutput]:
    query = (
        select(Page)
        .options(current_page_name())
        .join(PageSubscription, PageSubscription.page_id == Page.id)
        .join(User, User.id == PageSubscription.user_id)
        .where(
            User.id == actor.user_id,
            Page.deleted_at.is_(None),
            page_content_visible(has_role(actor, Role.ADMINISTRATOR)),
        )
        .order_by(Page.id)
    )
    return await paginate(
        session,
        query,
        params,
        PageSubscriptionOutput,
        settings=settings,
        context=f"page-subscriptions:{actor.user_id}",
    )


@router.put(
    "/{page_id}/subscription", status_code=204, responses={404: {"model": Problem}}
)
async def subscribe_to_page(
    page_id: UUID, session: DbSession, actor: Permissions
) -> None:
    await subscribe(session, page_id, actor)


@router.delete("/{page_id}/subscription", status_code=204)
async def unsubscribe_from_page(
    page_id: UUID, session: DbSession, actor: Permissions
) -> None:
    await unsubscribe(session, page_id, actor.user_id)


@router.get("/{page_id}")
async def get_community_page(
    page_id: UUID,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
) -> CommunityPageOutput:
    return await page_output(
        session, await reader_page(session, page_id, actor.user_id), actor, settings
    )


@router.post("/clubs", status_code=201)
async def create_club(
    data: CommunityPageInput,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
    _profile: ProfiledUser,
) -> CommunityPageOutput:
    if actor.account_type != "student":
        raise ProblemError(FORBIDDEN)
    await lock_candidate(session, actor.user_id)
    page = Page(
        kind=PageKind.CLUB,
        owner_id=actor.user_id,
        name=clean(data.name, settings.listing_title_max_length, required=True),
        description=clean(data.description, settings.listing_description_max_length),
    )
    session.add(page)
    await session.flush()
    if data.cover_id is not None:
        await attach_cover(session, page, actor.user_id, data.cover_id)
    return await page_output(session, page, actor, settings)


@admin_router.post(
    "/areas", status_code=201, dependencies=[Depends(require_roles(Role.ADMINISTRATOR))]
)
async def create_area_community_page(
    data: AreaPageInput,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
) -> CommunityPageOutput:
    if data.kind not in (PageKind.DORMITORY, PageKind.FACULTY):
        raise ProblemError(CONFLICT)
    model = Dormitory if data.kind == PageKind.DORMITORY else Faculty
    if (
        await session.get(
            model, data.area_id, with_for_update={"read": True, "key_share": True}
        )
        is None
    ):
        raise ProblemError(NOT_FOUND)
    page_id = await session.scalar(
        insert(Page)
        .values(
            kind=data.kind,
            dormitory_id=data.area_id if data.kind == PageKind.DORMITORY else None,
            faculty_id=data.area_id if data.kind == PageKind.FACULTY else None,
            name=clean(data.name, settings.listing_title_max_length, required=True),
            description=clean(
                data.description, settings.listing_description_max_length
            ),
        )
        .on_conflict_do_nothing()
        .returning(Page.id)
    )
    if page_id is None:
        raise ProblemError(CONFLICT)
    page = await session.get_one(Page, page_id)
    if data.cover_id is not None:
        await attach_cover(session, page, actor.user_id, data.cover_id)
    await record_action(
        session,
        actor_id=actor.user_id,
        action="community.page.create",
        object_type="community_page",
        object_id=page.id,
    )
    return await page_output(session, page, actor, settings)


@router.get("/{page_id}/editors")
@admin_router.get("/{page_id}/editors", operation_id="admin_list_club_editors")
async def list_club_editors(
    page_id: UUID,
    session: DbSession,
    actor: Permissions,
) -> EditorList:
    page = await get_page(session, page_id)
    require_club(page)
    if page.owner_id != actor.user_id and not (
        has_role(actor, Role.ADMINISTRATOR) or has_role(actor, Role.MODERATOR)
    ):
        raise ProblemError(FORBIDDEN)
    rows = await session.execute(
        select(User.id, User.first_name, User.last_name, PageEditor.assigned_at)
        .join(PageEditor, PageEditor.user_id == User.id)
        .where(PageEditor.page_id == page_id)
        .order_by(PageEditor.assigned_at, User.id)
    )
    return EditorList(
        items=[
            EditorOutput(
                id=user_id,
                name=" ".join(part for part in (first, last) if part),
                assigned_at=assigned,
            )
            for user_id, first, last, assigned in rows
        ]
    )


def require_club_owner(page: Page, actor: Permissions) -> None:
    require_club(page)
    if page.owner_id != actor.user_id:
        raise ProblemError(FORBIDDEN)


@router.post("/{page_id}/editors", status_code=204)
async def add_club_editor(
    page_id: UUID,
    data: MemberInput,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
) -> None:
    require_club_owner(await get_page(session, page_id), actor)
    await lock_candidate(session, data.user_id)
    page = await get_page(session, page_id, lock=True)
    require_club_owner(page, actor)
    await assign_editor(session, page, data.user_id, settings)


@router.delete("/{page_id}/editors/{user_id}", status_code=204)
async def delete_club_editor(
    page_id: UUID,
    user_id: UUID,
    session: DbSession,
    actor: Permissions,
) -> None:
    page = await get_page(session, page_id, lock=True)
    require_club_owner(page, actor)
    await remove_editor(session, page, user_id)


@admin_router.delete("/{page_id}/editors/{user_id}", status_code=204)
async def staff_remove_club_editor(
    page_id: UUID,
    user_id: UUID,
    session: DbSession,
    actor: Permissions,
) -> None:
    page = await get_page(session, page_id, lock=True)
    require_club(page)
    await remove_editor(session, page, user_id)
    await record_action(
        session,
        actor_id=actor.user_id,
        action="community.editor.remove",
        object_type="community_page",
        object_id=page.id,
        participant_ids=[user_id],
    )


@router.put("/{page_id}/transfer", status_code=204)
async def offer_club_transfer(
    page_id: UUID,
    data: MemberInput,
    session: DbSession,
    actor: Permissions,
) -> None:
    require_club_owner(await get_page(session, page_id), actor)
    await lock_candidate(session, data.user_id)
    page = await get_page(session, page_id, lock=True)
    require_club_owner(page, actor)
    if page.owner_id == data.user_id:
        raise ProblemError(CONFLICT)
    page.transfer_to_id = data.user_id


@router.delete("/{page_id}/transfer", status_code=204)
async def cancel_club_transfer(
    page_id: UUID,
    session: DbSession,
    actor: Permissions,
) -> None:
    page = await get_page(session, page_id, lock=True)
    require_club(page)
    if actor.user_id not in (page.owner_id, page.transfer_to_id):
        raise ProblemError(FORBIDDEN)
    page.transfer_to_id = None


@router.post("/{page_id}/transfer/accept", status_code=204)
async def accept_club_transfer(
    page_id: UUID,
    session: DbSession,
    actor: Permissions,
) -> None:
    await lock_candidate(session, actor.user_id)
    page = await get_page(session, page_id, lock=True)
    require_club(page)
    if actor.user_id != page.transfer_to_id:
        raise ProblemError(FORBIDDEN)
    await set_owner(session, page, actor.user_id, actor.user_id)


@admin_router.put("/{page_id}/transfer", status_code=204)
async def force_club_transfer(
    page_id: UUID,
    data: MemberInput,
    session: DbSession,
    actor: Permissions,
) -> None:
    await lock_candidate(session, data.user_id)
    page = await get_page(session, page_id, lock=True)
    require_club(page)
    await set_owner(session, page, data.user_id, actor.user_id)


@router.delete("/{page_id}", status_code=204)
@admin_router.delete("/{page_id}", status_code=204, operation_id="admin_delete_club")
async def delete_club(
    page_id: UUID,
    session: DbSession,
    actor: Permissions,
) -> None:
    page = await get_page(session, page_id, lock=True)
    require_club(page)
    if page.owner_id != actor.user_id and not has_role(actor, Role.ADMINISTRATOR):
        raise ProblemError(FORBIDDEN)
    await remove_page(session, page)
    cover = await session.scalar(
        select(File).where(File.page_id == page_id).with_for_update()
    )
    if cover is not None:
        await expire_media(session, cover)
    await record_action(
        session,
        actor_id=actor.user_id,
        action="community.club.delete",
        object_type="community_page",
        object_id=page.id,
    )


@router.get("/{page_id}/posts")
async def list_page_posts(  # noqa: PLR0913, PLR0917 - request context and pagination
    page_id: UUID,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
    response: Response,
    offset: Annotated[int, Query(ge=0)] = 0,
    limit: ListLimit = 30,
) -> PagePostList:
    response.headers["Cache-Control"] = "private, no-store"
    page = await reader_page(session, page_id, actor.user_id)
    if not await can_view_page_content(session, page.id, actor):
        raise ProblemError(FORBIDDEN)
    editor = await can_edit(session, page, actor)
    visible = (Post.status == PostStatus.PUBLISHED) | (
        (Post.status == PostStatus.HIDDEN) & (Post.author_id == actor.user_id)
    )
    posts = await session.scalars(
        select(Post)
        .where(Post.page_id == page.id, visible)
        .order_by(
            case((Post.pinned_until > clock.now(), 1), else_=0).desc(),
            Post.created_at.desc(),
            Post.id.desc(),
        )
        .offset(offset)
        .limit(limit)
    )
    return PagePostList(
        items=[
            await post_output(session, page, post, actor, settings, editor=editor)
            for post in posts
        ]
    )


async def write_post(  # noqa: PLR0913 - write context
    session: DbSession,
    post: Post,
    data: PagePostInput,
    actor: Permissions,
    settings: Settings,
    *,
    create: bool = False,
) -> None:
    poll = data.poll
    if (post.kind == "poll") != (poll is not None):
        raise ProblemError(CONFLICT)
    body = clean(
        data.body,
        settings.listing_title_max_length
        if poll
        else settings.listing_description_max_length,
        required=poll is not None,
    )
    if (not body and not data.photo_ids) or (
        data.pinned_until and data.pinned_until <= clock.now()
    ):
        raise ProblemError(CONFLICT)
    if create:
        post.body = body
        session.add(post)
        await session.flush()
    previous_poll = (
        await write_poll(session, post, poll, body, settings, create=create)
        if poll
        else None
    )
    if not create and (
        previous_poll is not None
        or body != post.body
        or data.photo_ids != post.photo_ids
    ):
        if poll and previous_poll is None:
            previous_poll = poll
        session.add(
            PublicationVersion(
                publication_id=post.id,
                body=post.body or "",
                photo_ids=post.photo_ids,
                poll=previous_poll.model_dump(mode="json") if previous_poll else None,
            )
        )
        post.edited_at = clock.now()
    post.body = body
    post.closed = data.closed
    post.pinned_until = data.pinned_until
    await set_post_photos(session, post, actor.user_id, data.photo_ids, settings)
    await record_action(
        session,
        actor_id=actor.user_id,
        action="community.post.publish" if create else "community.post.edit",
        object_type="publication",
        object_id=post.id,
    )


@router.post("/{page_id}/posts", status_code=201)
async def publish_page_post(
    page_id: UUID,
    data: PagePostInput,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
) -> PagePostOutput:
    page = await reader_page(session, page_id, actor.user_id, lock=True)
    if page.frozen:
        raise ProblemError(CONFLICT)
    if not await can_edit(session, page, actor):
        raise ProblemError(FORBIDDEN)
    post = Post(
        kind="poll" if data.poll is not None else "post",
        page_id=page.id,
        author_id=actor.user_id,
    )
    await write_post(session, post, data, actor, settings, create=True)
    if page.kind == PageKind.CLUB:
        page.last_published_at = post.created_at
        page.inactive = False
    add_message(session, FAN_OUT_PAGE_POST, {"post_id": str(post.id)})
    return await post_output(session, page, post, actor, settings, editor=True)


async def page_post(
    session: DbSession, page_id: UUID, post_id: UUID, actor: Permissions
) -> tuple[Page, Post]:
    page = await reader_page(session, page_id, actor.user_id, lock=True)
    post = await get_post(session, post_id, lock=True)
    if post.page_id != page.id:
        raise ProblemError(NOT_FOUND)
    return page, post


@router.put("/{page_id}/posts/{post_id}/comments", status_code=204)
async def set_post_comments(
    page_id: UUID, post_id: UUID, closed: bool, session: DbSession, actor: Permissions
) -> None:
    page, post = await page_post(session, page_id, post_id, actor)
    await require_post_editor(session, page, post, actor)
    if post.status != PostStatus.PUBLISHED:
        raise ProblemError(CONFLICT)
    post.closed = closed
    await record_action(
        session,
        actor_id=actor.user_id,
        action="community.post.edit",
        object_type="publication",
        object_id=post.id,
    )


@router.put("/{page_id}/posts/{post_id}/vote", status_code=204)
async def vote_on_page_poll(
    page_id: UUID,
    post_id: UUID,
    data: PollVoteInput,
    session: DbSession,
    actor: Permissions,
) -> None:
    # Order the account lock before page/publication locks, as anonymization does.
    user = await session.get_one(
        User, actor.user_id, with_for_update={"read": True}, populate_existing=True
    )
    if user.anonymized_at is not None or user.account_type != actor.account_type:
        raise ProblemError(FORBIDDEN)
    page, post = await page_post(session, page_id, post_id, actor)
    if not await can_vote_on_page(session, page, actor):
        raise ProblemError(FORBIDDEN)
    await cast_vote(session, post, await get_poll(session, post), actor.user_id, data)


@router.get("/{page_id}/posts/{post_id}/options/{option_id}/voters")
async def list_page_poll_voters(  # noqa: PLR0913, PLR0917 - request context
    page_id: UUID,
    post_id: UUID,
    option_id: UUID,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
    params: PageQuery,
    response: Response,
) -> CursorPage[PollVoter]:
    response.headers["Cache-Control"] = "private, no-store"
    page = await reader_page(session, page_id, actor.user_id)
    if not await can_view_page_content(session, page.id, actor):
        raise ProblemError(FORBIDDEN)
    post = await get_post(session, post_id)
    if post.page_id != page.id or not (
        post.status == PostStatus.PUBLISHED
        or (post.status == PostStatus.HIDDEN and post.author_id == actor.user_id)
    ):
        raise ProblemError(NOT_FOUND)
    return await poll_voters(
        session,
        post,
        await get_poll(session, post),
        option_id,
        params,
        settings,
        user_id=actor.user_id,
    )


@router.put("/{page_id}/posts/{post_id}")
async def edit_page_post(  # noqa: PLR0913, PLR0917 - route parameters and context
    page_id: UUID,
    post_id: UUID,
    data: PagePostInput,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
) -> PagePostOutput:
    page, post = await page_post(session, page_id, post_id, actor)
    await require_post_editor(session, page, post, actor)
    if post.status != PostStatus.PUBLISHED:
        raise ProblemError(CONFLICT)
    await write_post(session, post, data, actor, settings)
    return await post_output(session, page, post, actor, settings, editor=True)


@router.delete("/{page_id}/posts/{post_id}", status_code=204)
async def delete_page_post(
    page_id: UUID,
    post_id: UUID,
    session: DbSession,
    actor: Permissions,
) -> None:
    page, post = await page_post(session, page_id, post_id, actor)
    await require_post_editor(session, page, post, actor)
    mark_deleted(post)
    await record_action(
        session,
        actor_id=actor.user_id,
        action="community.post.delete",
        object_type="publication",
        object_id=post.id,
    )


@admin_router.get("/posts/{post_id}/evidence")
async def read_page_post_evidence(
    post_id: UUID,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
    response: Response,
) -> PostEvidence:
    response.headers["Cache-Control"] = "private, no-store"
    post = await get_post(session, post_id)
    cutoff = clock.now() - settings.publication_retention
    page = await session.get(Page, post.page_id) if post.page_id else None
    if page is None or (post.deleted_at and post.deleted_at <= cutoff):
        raise ProblemError(NOT_FOUND)
    case_id = await session.scalar(
        select(ComplaintCase.id)
        .where(
            ComplaintCase.target_type == ComplaintTargetType.PUBLICATION,
            ComplaintCase.target_id == post.id,
        )
        .order_by(ComplaintCase.created_at.desc(), ComplaintCase.id.desc())
        .limit(1)
    )
    if case_id is None and post.moderation_decision_id is None:
        raise ProblemError(NOT_FOUND)
    await record_action(
        session,
        actor_id=actor.user_id,
        action="community.post.evidence",
        object_type="publication",
        object_id=post.id,
        participant_ids=[post.author_id] if post.author_id else [],
        details={"case_id": case_id},
    )
    versions = await session.scalars(
        select(PublicationVersion)
        .where(
            PublicationVersion.publication_id == post.id,
            PublicationVersion.created_at > cutoff,
        )
        .order_by(PublicationVersion.created_at.desc(), PublicationVersion.id.desc())
    )
    return PostEvidence(
        post=await post_output(
            session, page, post, actor, settings, editor=False, evidence=True
        ),
        versions=[
            PostRevision(
                body=version.body,
                replaced_at=version.created_at,
                poll=PollInput.model_validate(version.poll) if version.poll else None,
                photos=await photos(session, version.photo_ids, settings),
            )
            for version in versions
        ],
    )


@admin_router.delete("/posts/{post_id}", status_code=204)
async def moderate_page_post_delete(
    post_id: UUID,
    data: HideInput,
    session: DbSession,
    actor: Permissions,
) -> None:
    post = await get_post(session, post_id, lock=True)
    assert post.author_id is not None  # noqa: S101 - post placement constraint
    before = {
        "hide_source": post.hide_source,
        "moderation_decision_id": post.moderation_decision_id,
        "pinned_until": post.pinned_until,
    }
    mark_deleted(post)
    decision = await record_action(
        session,
        actor_id=actor.user_id,
        action=CONTENT_REMOVE_ACTION,
        object_type="publication",
        object_id=post.id,
        participant_ids=[post.author_id],
        before=before,
        after={"status": PostStatus.DELETED},
        reason=data.reason,
    )
    post.moderation_decision_id = decision.id
    notify(
        session,
        {post.author_id},
        "moderation.hidden",
        {
            "decision_id": str(decision.id),
            "target_id": str(post.id),
            "target_type": "publication",
            "hidden": True,
            "reason": data.reason,
        },
        message=N_("A moderator removed your post."),
        event_id=decision.id,
    )


@router.put("/{page_id}/listing-tag", status_code=204)
async def set_club_listing_tag(
    page_id: UUID,
    data: ClubTagInput,
    session: DbSession,
    actor: Permissions,
) -> None:
    listing = await locked(session, data.listing_id)
    actor.require_author(listing.author_id)
    if not data.tagged:
        if listing.club_page_id == page_id:
            listing.club_page_id = None
        return
    if listing.kind == "publication" or listing.status == ListingStatus.HIDDEN:
        raise ProblemError(CONFLICT)
    await require_club_editor(session, page_id, actor.user_id)
    listing.club_page_id = page_id
