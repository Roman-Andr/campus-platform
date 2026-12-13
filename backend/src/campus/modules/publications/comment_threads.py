"""Read models and shared projections for publication threads."""

from uuid import UUID

from pydantic import BaseModel, ConfigDict
from sqlalchemy import exists, select, true
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import aliased
from sqlalchemy.sql import ColumnElement

from campus.core.web import Instant
from campus.modules.identity import User
from campus.modules.publications.models import PostStatus, PublicationComment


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


async def read_thread_comments(  # noqa: PLR0913 - request scope and pagination
    session: AsyncSession,
    publication_id: UUID,
    *,
    viewer_id: UUID,
    can_hide: bool,
    offset: int,
    limit: int,
    visible: ColumnElement[bool] | None = None,
) -> list[CommentOutput]:
    comment = PublicationComment
    child = aliased(comment)
    parent = aliased(comment)
    rows = await session.execute(
        select(comment, User, parent.body)
        .outerjoin(User, User.id == comment.author_id)
        .outerjoin(
            parent,
            (parent.id == comment.parent_id)
            & (parent.publication_id == comment.publication_id)
            & (parent.status == PostStatus.PUBLISHED),
        )
        .where(
            comment.publication_id == publication_id,
            visible if visible is not None else true(),
            (comment.status == PostStatus.PUBLISHED)
            | ((comment.status == PostStatus.HIDDEN) & (comment.author_id == viewer_id))
            | (
                (comment.status == PostStatus.DELETED)
                & exists(
                    select(child.id).where(
                        child.parent_id == comment.id,
                        child.publication_id == comment.publication_id,
                        child.status == PostStatus.PUBLISHED,
                    )
                )
            ),
        )
        .order_by(comment.created_at, comment.id)
        .offset(offset)
        .limit(limit)
    )
    return [
        comment_output(
            item,
            user,
            quote,
            own=item.author_id == viewer_id,
            can_hide=can_hide,
        )
        for item, user, quote in rows
    ]
