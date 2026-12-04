"""Shared placement and visibility rules for forum publications."""

from uuid import UUID

from sqlalchemy import and_, or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.sql.elements import ColumnElement

from campus.core.web import ProblemError
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import AreaKind, User, confirmed_areas
from campus.modules.publications.models import ForumSection, PostStatus, Publication


async def visible_sections(session: AsyncSession, user_id: UUID) -> ColumnElement[bool]:
    user = await session.get_one(User, user_id)
    areas = await confirmed_areas(session, user)
    clauses = [
        and_(ForumSection.dormitory_id.is_(None), ForumSection.faculty_id.is_(None))
    ]
    if dormitory := areas.get(AreaKind.DORMITORY):
        clauses.append(ForumSection.dormitory_id == dormitory)
    if faculty := areas.get(AreaKind.FACULTY):
        clauses.append(ForumSection.faculty_id == faculty)
    return or_(*clauses)


async def get_section(session: AsyncSession, section_id: UUID) -> ForumSection:
    section = await session.get(ForumSection, section_id)
    if section is None:
        raise ProblemError(NOT_FOUND)
    return section


async def get_topic(
    session: AsyncSession, topic_id: UUID, *, lock: bool = False
) -> Publication:
    topic = await session.get(
        Publication, topic_id, with_for_update=lock, populate_existing=lock
    )
    if topic is None or topic.forum_section_id is None:
        raise ProblemError(NOT_FOUND)
    return topic


async def require_visible_topic(
    session: AsyncSession,
    topic: Publication,
    user_id: UUID,
    *,
    allow_own_hidden: bool = False,
) -> ForumSection:
    if topic.status != PostStatus.PUBLISHED and not (
        allow_own_hidden
        and topic.status == PostStatus.HIDDEN
        and topic.author_id == user_id
    ):
        raise ProblemError(NOT_FOUND)
    section = await session.scalar(
        select(ForumSection).where(
            ForumSection.id == topic.forum_section_id,
            await visible_sections(session, user_id),
        )
    )
    if section is None:
        raise ProblemError(NOT_FOUND)
    return section
