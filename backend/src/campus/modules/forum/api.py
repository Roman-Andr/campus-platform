"""Student forum channels, topics and replies."""

from typing import Annotated
from uuid import UUID

from fastapi import Query, Response
from pydantic import BaseModel, ConfigDict
from sqlalchemy import Select, case, exists, func, literal_column, select
from sqlalchemy.orm import aliased
from sqlalchemy.sql.elements import ColumnElement

from campus.core import clock
from campus.core.audit import record_action
from campus.core.i18n import N_
from campus.core.web import DbSession, Instant, Problem, ProblemError, api_router
from campus.core.web.problems import NOT_FOUND
from campus.modules.forum.service import can_write, headman, moderator
from campus.modules.identity import FORBIDDEN, Permissions, ProfiledUser, User
from campus.modules.notifications import effective_settings, notify
from campus.modules.publications import (
    CONFLICT,
    CommunitySettings,
    ForumSection,
    PostStatus,
    Publication,
    PublicationComment,
    PublicationVersion,
    add_comment,
    clean,
    delete_comment,
    get_comment,
    get_topic,
    mark_deleted,
    require_visible_topic,
    revise_comment,
    visible_sections,
)

router = api_router(prefix="/forum", tags=["Forum"])
Offset = Annotated[int, Query(ge=0)]
Limit = Annotated[int, Query(ge=1, le=100)]


class SectionOutput(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    name: str
    name_ru: str
    dormitory_id: UUID | None
    faculty_id: UUID | None
    archived: bool
    can_create: bool = False


class SectionList(BaseModel):
    items: list[SectionOutput]


class TopicInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str
    body: str


class TopicFlags(BaseModel):
    model_config = ConfigDict(extra="forbid")
    solved: bool | None = None
    accepted_comment_id: UUID | None = None
    closed: bool | None = None
    pinned_until: Instant | None = None
    unpin: bool = False


class TopicOutput(BaseModel):
    id: UUID
    section_id: UUID
    author_id: UUID
    title: str
    body: str
    status: PostStatus
    hide_source: str | None
    created_at: Instant
    edited_at: Instant | None
    solved: bool
    accepted_comment_id: UUID | None = None
    closed: bool
    pinned_until: Instant | None
    can_edit: bool
    can_delete: bool
    can_solve: bool
    can_close: bool
    can_pin: bool
    can_hide: bool
    can_reply: bool


class TopicList(BaseModel):
    items: list[TopicOutput]


class CommentInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    body: str


class ReplyInput(CommentInput):
    parent_id: UUID | None = None


class CommentOutput(BaseModel):
    id: UUID
    parent_id: UUID | None
    author_id: UUID | None
    author_name: str | None
    body: str | None
    quote: str | None
    status: PostStatus
    hide_source: str | None
    created_at: Instant
    edited_at: Instant | None
    can_edit: bool
    can_delete: bool
    can_hide: bool


class CommentList(BaseModel):
    items: list[CommentOutput]


def topic_output(
    topic: Publication, section: ForumSection, actor: Permissions
) -> TopicOutput:
    assert topic.author_id is not None  # noqa: S101 - topic placement constraint
    own = topic.author_id == actor.user_id
    active = topic.status == PostStatus.PUBLISHED
    scoped = headman(actor, section)
    staff = moderator(actor)
    return TopicOutput(
        id=topic.id,
        section_id=section.id,
        author_id=topic.author_id,
        title=topic.title or "",
        body=topic.body or "",
        status=PostStatus(topic.status),
        hide_source=topic.hide_source,
        created_at=topic.created_at,
        edited_at=topic.edited_at,
        solved=topic.solved,
        accepted_comment_id=topic.accepted_comment_id,
        closed=topic.closed,
        pinned_until=topic.pinned_until
        if topic.pinned_until and topic.pinned_until > clock.now()
        else None,
        can_edit=own and active,
        can_delete=own,
        can_solve=active and (own or staff),
        can_pin=active and (scoped or staff),
        can_close=active and (own or scoped or staff),
        can_hide=active and scoped,
        can_reply=active and not topic.closed and can_write(actor),
    )


def comment_output(
    comment: PublicationComment,
    user: User | None,
    quote: str | None,
    *,
    own: bool,
    can_hide: bool,
) -> CommentOutput:
    active = comment.status == PostStatus.PUBLISHED
    deleted = comment.status == PostStatus.DELETED
    return CommentOutput(
        id=comment.id,
        parent_id=comment.parent_id,
        author_id=None if deleted else comment.author_id,
        author_name=" ".join(filter(None, (user.first_name, user.last_name)))
        if user and not deleted
        else None,
        body=None if deleted else comment.body,
        quote=quote,
        status=PostStatus(comment.status),
        hide_source=comment.hide_source,
        created_at=comment.created_at,
        edited_at=None if deleted else comment.edited_at,
        can_edit=own and active,
        can_delete=own and not deleted,
        can_hide=can_hide and active,
    )


@router.get("/sections")
async def list_forum_sections(
    session: DbSession, actor: Permissions, response: Response
) -> SectionList:
    response.headers["Cache-Control"] = "private, no-store"
    sections = await session.scalars(
        select(ForumSection)
        .where(
            ~ForumSection.archived,
            await visible_sections(session, actor.user_id),
        )
        .order_by(ForumSection.created_at, ForumSection.id)
    )
    return SectionList(
        items=[
            SectionOutput.model_validate(section).model_copy(
                update={"can_create": can_write(actor)}
            )
            for section in sections
        ]
    )


async def topic_list(
    session: DbSession,
    actor: Permissions,
    query: Select[Publication, ForumSection],
    offset: int,
    limit: int,
) -> TopicList:
    rows = await session.execute(
        query.order_by(
            case((Publication.pinned_until > clock.now(), 1), else_=0).desc(),
            Publication.created_at.desc(),
            Publication.id.desc(),
        )
        .offset(offset)
        .limit(limit)
    )
    return TopicList(
        items=[topic_output(topic, section, actor) for topic, section in rows]
    )


@router.get("/sections/{section_id}/topics")
async def list_forum_topics(  # noqa: PLR0913, PLR0917 - request context and pagination
    section_id: UUID,
    session: DbSession,
    actor: Permissions,
    response: Response,
    offset: Offset = 0,
    limit: Limit = 30,
) -> TopicList:
    response.headers["Cache-Control"] = "private, no-store"
    section = await session.scalar(
        select(ForumSection).where(
            ForumSection.id == section_id,
            await visible_sections(session, actor.user_id),
        )
    )
    if section is None:
        raise ProblemError(NOT_FOUND)
    query = (
        select(Publication, ForumSection)
        .join(ForumSection)
        .where(
            ForumSection.id == section_id,
            (Publication.status == PostStatus.PUBLISHED)
            | (
                (Publication.status == PostStatus.HIDDEN)
                & (Publication.author_id == actor.user_id)
            ),
        )
    )
    return await topic_list(session, actor, query, offset, limit)


def matches(document: ColumnElement[str], query: str) -> ColumnElement[bool]:
    ru: ColumnElement[str] = literal_column("'russian'::regconfig")
    en: ColumnElement[str] = literal_column("'english'::regconfig")
    vector = func.to_tsvector(ru, document).op("||")(func.to_tsvector(en, document))
    terms = func.plainto_tsquery(ru, query).op("||")(func.plainto_tsquery(en, query))
    return vector.bool_op("@@")(terms)


@router.get("/search")
async def search_forum(  # noqa: PLR0913, PLR0917 - request context and pagination
    q: Annotated[str, Query(min_length=1, max_length=200)],
    session: DbSession,
    actor: Permissions,
    response: Response,
    offset: Offset = 0,
    limit: Limit = 30,
) -> TopicList:
    response.headers["Cache-Control"] = "private, no-store"
    answers = select(PublicationComment.id).where(
        PublicationComment.publication_id == Publication.id,
        PublicationComment.status == PostStatus.PUBLISHED,
        matches(func.coalesce(PublicationComment.body, ""), q),
    )
    discussion = func.concat(Publication.title, " ", Publication.body)
    query = (
        select(Publication, ForumSection)
        .join(ForumSection)
        .where(
            Publication.status == PostStatus.PUBLISHED,
            await visible_sections(session, actor.user_id),
            matches(discussion, q) | exists(answers),
        )
    )
    return await topic_list(session, actor, query, offset, limit)


@router.post("/sections/{section_id}/topics", status_code=201)
async def create_forum_topic(
    section_id: UUID,
    data: TopicInput,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
    _profile: ProfiledUser,
) -> TopicOutput:
    section = await session.scalar(
        select(ForumSection)
        .where(
            ForumSection.id == section_id,
            await visible_sections(session, actor.user_id),
        )
        .with_for_update()
    )
    if section is None:
        raise ProblemError(NOT_FOUND)
    if not can_write(actor):
        raise ProblemError(FORBIDDEN)
    if section.archived:
        raise ProblemError(CONFLICT)
    topic = Publication(
        kind="topic",
        forum_section_id=section.id,
        author_id=actor.user_id,
        title=clean(data.title, settings.listing_title_max_length, required=True),
        body=clean(data.body, settings.listing_description_max_length, required=True),
    )
    session.add(topic)
    await session.flush()
    return topic_output(topic, section, actor)


@router.get("/topics/{topic_id}")
async def read_forum_topic(
    topic_id: UUID,
    session: DbSession,
    actor: Permissions,
    response: Response,
) -> TopicOutput:
    response.headers["Cache-Control"] = "private, no-store"
    topic = await get_topic(session, topic_id)
    section = await require_visible_topic(
        session, topic, actor.user_id, allow_own_hidden=True
    )
    return topic_output(topic, section, actor)


@router.put("/topics/{topic_id}")
async def edit_forum_topic(
    topic_id: UUID,
    data: TopicInput,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
) -> TopicOutput:
    topic = await get_topic(session, topic_id, lock=True)
    section = await require_visible_topic(
        session, topic, actor.user_id, allow_own_hidden=True
    )
    if topic.author_id != actor.user_id:
        raise ProblemError(FORBIDDEN)
    if topic.status != PostStatus.PUBLISHED:
        raise ProblemError(CONFLICT)
    title = clean(data.title, settings.listing_title_max_length, required=True)
    body = clean(data.body, settings.listing_description_max_length, required=True)
    if (title, body) != (topic.title, topic.body):
        session.add(
            PublicationVersion(
                publication_id=topic.id,
                title=topic.title,
                body=topic.body or "",
                photo_ids=[],
            )
        )
        topic.title = title
        topic.body = body
        topic.edited_at = clock.now()
    return topic_output(topic, section, actor)


@router.delete("/topics/{topic_id}", status_code=204)
async def delete_forum_topic(
    topic_id: UUID, session: DbSession, actor: Permissions
) -> None:
    topic = await get_topic(session, topic_id, lock=True)
    await require_visible_topic(session, topic, actor.user_id, allow_own_hidden=True)
    if topic.author_id != actor.user_id:
        raise ProblemError(FORBIDDEN)
    mark_deleted(topic)


async def apply_topic_flags(
    session: DbSession,
    topic: Publication,
    section: ForumSection,
    actor: Permissions,
    data: TopicFlags,
) -> TopicOutput:
    if topic.status != PostStatus.PUBLISHED:
        raise ProblemError(CONFLICT)
    current = topic_output(topic, section, actor)
    if data.solved is not None or data.accepted_comment_id is not None:
        if not current.can_solve:
            raise ProblemError(FORBIDDEN)
        if data.accepted_comment_id is not None:
            accepted = await get_comment(session, data.accepted_comment_id)
            if (
                data.solved is False
                or accepted.publication_id != topic.id
                or accepted.status != PostStatus.PUBLISHED
                or accepted.parent_id is not None
            ):
                raise ProblemError(CONFLICT)
            topic.accepted_comment_id = accepted.id
            topic.solved = True
        else:
            topic.solved = data.solved is True
            if not topic.solved:
                topic.accepted_comment_id = None
    if data.closed is not None:
        if not current.can_close or (not data.closed and not current.can_pin):
            raise ProblemError(FORBIDDEN)
        topic.closed = data.closed
    if "pinned_until" in data.model_fields_set or data.unpin:
        if not current.can_pin:
            raise ProblemError(FORBIDDEN)
        if data.pinned_until and (data.unpin or data.pinned_until <= clock.now()):
            raise ProblemError(CONFLICT)
        topic.pinned_until = data.pinned_until
    await record_action(
        session,
        actor_id=actor.user_id,
        action="forum.topic.flags",
        object_type="publication",
        object_id=topic.id,
        after=data.model_dump(mode="json", exclude_unset=True),
    )
    return topic_output(topic, section, actor)


@router.patch("/topics/{topic_id}/flags")
async def set_forum_topic_flags(
    topic_id: UUID,
    data: TopicFlags,
    session: DbSession,
    actor: Permissions,
) -> TopicOutput:
    topic = await get_topic(session, topic_id, lock=True)
    section = await require_visible_topic(session, topic, actor.user_id)
    return await apply_topic_flags(session, topic, section, actor, data)


@router.get("/topics/{topic_id}/comments")
async def list_forum_comments(  # noqa: PLR0913, PLR0917 - request context and pagination
    topic_id: UUID,
    session: DbSession,
    actor: Permissions,
    response: Response,
    offset: Offset = 0,
    limit: Limit = 50,
) -> CommentList:
    response.headers["Cache-Control"] = "private, no-store"
    topic = await get_topic(session, topic_id)
    section = await require_visible_topic(session, topic, actor.user_id)
    comment = PublicationComment
    child = aliased(comment)
    parent = aliased(comment)
    rows = await session.execute(
        select(comment, User, parent.body)
        .outerjoin(User, User.id == comment.author_id)
        .outerjoin(
            parent,
            (parent.id == comment.parent_id) & (parent.status == PostStatus.PUBLISHED),
        )
        .where(
            comment.publication_id == topic.id,
            (comment.status == PostStatus.PUBLISHED)
            | (
                (comment.status == PostStatus.HIDDEN)
                & (comment.author_id == actor.user_id)
            )
            | (
                (comment.status == PostStatus.DELETED)
                & exists(
                    select(child.id).where(
                        child.parent_id == comment.id,
                        child.status == PostStatus.PUBLISHED,
                    )
                )
            ),
        )
        .order_by(comment.created_at, comment.id)
        .offset(offset)
        .limit(limit)
    )
    return CommentList(
        items=[
            comment_output(
                item,
                user,
                quote,
                own=item.author_id == actor.user_id,
                can_hide=headman(actor, section),
            )
            for item, user, quote in rows
        ]
    )


@router.post(
    "/topics/{topic_id}/comments", status_code=201, responses={429: {"model": Problem}}
)
async def create_forum_comment(
    topic_id: UUID,
    data: ReplyInput,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
    _profile: ProfiledUser,
) -> CommentOutput:
    topic = await get_topic(session, topic_id, lock=True)
    section = await require_visible_topic(session, topic, actor.user_id)
    if not can_write(actor):
        raise ProblemError(FORBIDDEN)
    body = clean(data.body, settings.publication_comment_max_length, required=True)
    comment = await add_comment(
        session, topic, actor.user_id, body, data.parent_id, settings
    )
    parent = await get_comment(session, data.parent_id) if data.parent_id else None
    recipients = {topic.author_id: ["forum.topic_reply"]}
    if parent is not None:
        recipients.setdefault(parent.author_id, []).insert(0, "forum.comment_reply")
    for recipient, kinds in recipients.items():
        if recipient is None or recipient == actor.user_id:
            continue
        visible = await session.scalar(
            select(ForumSection.id).where(
                ForumSection.id == section.id,
                await visible_sections(session, recipient),
            )
        )
        if visible is None:
            continue
        disabled = (
            await effective_settings(session, recipient, settings)
        ).disabled_types
        kind = next((kind for kind in kinds if kind not in disabled), None)
        if kind is None:
            continue
        notify(
            session,
            {recipient},
            kind,
            {"topic_id": str(topic.id), "comment_id": str(comment.id)},
            message=N_("You have a new forum reply."),
            event_id=comment.id,
        )
    return comment_output(
        comment,
        await session.get(User, actor.user_id),
        parent.body if parent else None,
        own=True,
        can_hide=headman(actor, section),
    )


async def own_comment(
    topic_id: UUID,
    comment_id: UUID,
    session: DbSession,
    actor: Permissions,
) -> tuple[PublicationComment, ForumSection]:
    topic = await get_topic(session, topic_id, lock=True)
    section = await require_visible_topic(session, topic, actor.user_id)
    comment = await get_comment(session, comment_id, lock=True)
    if comment.publication_id != topic.id or (
        comment.status != PostStatus.PUBLISHED and comment.author_id != actor.user_id
    ):
        raise ProblemError(NOT_FOUND)
    if comment.author_id != actor.user_id:
        raise ProblemError(FORBIDDEN)
    return comment, section


@router.put("/topics/{topic_id}/comments/{comment_id}")
async def edit_forum_comment(  # noqa: PLR0913, PLR0917 - request context and payload
    topic_id: UUID,
    comment_id: UUID,
    data: CommentInput,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
) -> CommentOutput:
    comment, section = await own_comment(topic_id, comment_id, session, actor)
    revise_comment(
        session,
        comment,
        clean(data.body, settings.publication_comment_max_length, required=True),
    )
    parent = (
        await get_comment(session, comment.parent_id) if comment.parent_id else None
    )
    return comment_output(
        comment,
        await session.get(User, actor.user_id),
        parent.body if parent and parent.status == PostStatus.PUBLISHED else None,
        own=True,
        can_hide=headman(actor, section),
    )


@router.delete("/topics/{topic_id}/comments/{comment_id}", status_code=204)
async def delete_forum_comment(
    topic_id: UUID,
    comment_id: UUID,
    session: DbSession,
    actor: Permissions,
) -> None:
    comment, _ = await own_comment(topic_id, comment_id, session, actor)
    delete_comment(comment)
