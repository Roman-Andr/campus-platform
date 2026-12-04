"""Shared comment writes and retention, independent of publication placement."""

from datetime import timedelta
from uuid import UUID

from sqlalchemy import delete, exists, func, select, text, update
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import aliased

from campus.core import clock
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.web import ProblemError, ProblemType
from campus.core.web.problems import NOT_FOUND
from campus.modules.publications.models import (
    CommentVersion,
    PostStatus,
    Publication,
    PublicationComment,
)
from campus.modules.publications.tagging import CONFLICT

COMMENT_RATE = ProblemType(
    "comment_rate_limit", 429, N_("Too many comments. Try again in a minute.")
)


async def get_comment(
    session: AsyncSession, comment_id: UUID, *, lock: bool = False
) -> PublicationComment:
    comment = await session.get(
        PublicationComment, comment_id, with_for_update=lock, populate_existing=lock
    )
    if comment is None:
        raise ProblemError(NOT_FOUND)
    return comment


async def add_comment(  # noqa: PLR0913, PLR0917 - validated comment and request context
    session: AsyncSession,
    publication: Publication,
    author_id: UUID,
    body: str,
    parent_id: UUID | None,
    settings: Settings,
) -> PublicationComment:
    """The caller locks the publication and authorizes access before this write."""
    if publication.closed or publication.status != PostStatus.PUBLISHED:
        raise ProblemError(CONFLICT)
    await session.execute(
        text("SELECT pg_advisory_xact_lock(hashtextextended(:key, 0))"),
        {"key": f"publication-comments:{author_id}"},
    )
    if parent_id is not None:
        parent = await get_comment(session, parent_id)
        if (
            parent.publication_id != publication.id
            or parent.status != PostStatus.PUBLISHED
        ):
            raise ProblemError(NOT_FOUND)
        if parent.parent_id is not None:
            raise ProblemError(CONFLICT)
    now = clock.now()
    count = await session.scalar(
        select(func.count())
        .select_from(PublicationComment)
        .where(
            PublicationComment.author_id == author_id,
            PublicationComment.created_at > now - timedelta(minutes=1),
        )
    )
    if count is not None and count >= settings.publication_comment_rate_limit:
        raise ProblemError(COMMENT_RATE)
    comment = PublicationComment(
        publication_id=publication.id,
        parent_id=parent_id,
        author_id=author_id,
        body=body,
        created_at=now,
    )
    session.add(comment)
    await session.flush()
    return comment


def revise_comment(
    session: AsyncSession, comment: PublicationComment, body: str
) -> None:
    if comment.status != PostStatus.PUBLISHED:
        raise ProblemError(CONFLICT)
    if comment.body != body:
        session.add(CommentVersion(comment_id=comment.id, body=comment.body or ""))
        comment.body = body
        comment.edited_at = clock.now()


def delete_comment(comment: PublicationComment) -> None:
    if comment.status == PostStatus.DELETED:
        raise ProblemError(CONFLICT)
    comment.status = PostStatus.DELETED
    comment.deleted_at = clock.now()
    comment.hide_source = None
    comment.moderation_decision_id = None


async def purge_comments(session: AsyncSession, settings: Settings) -> None:
    cutoff = clock.now() - settings.publication_retention
    expired = PublicationComment.deleted_at <= cutoff
    await session.execute(
        delete(CommentVersion).where(
            (CommentVersion.created_at <= cutoff)
            | CommentVersion.comment_id.in_(
                select(PublicationComment.id).where(expired)
            )
        )
    )
    child = aliased(PublicationComment)
    await session.execute(
        delete(PublicationComment).where(
            expired,
            ~exists(select(child.id).where(child.parent_id == PublicationComment.id)),
        )
    )
    await session.execute(
        update(PublicationComment)
        .where(expired, PublicationComment.body.is_not(None))
        .values(body=None, author_id=None, edited_at=None, moderation_decision_id=None)
    )
