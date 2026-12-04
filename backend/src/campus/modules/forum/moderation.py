"""Forum replies in the common complaints, sanctions and appeals workflow."""

from uuid import UUID

from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.audit import AuditRecord
from campus.core.config import Settings
from campus.core.web import ProblemError
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import User
from campus.modules.listings import ModerationObligation
from campus.modules.moderation import (
    ComplaintTarget,
    ComplaintTargetType,
    TargetInfo,
    register_target,
)
from campus.modules.publications import (
    PostHideSource,
    PostStatus,
    Publication,
    PublicationComment,
    get_comment,
    get_section,
    get_topic,
    require_visible_topic,
)


async def lock_forum_comment(
    session: AsyncSession, comment_id: UUID
) -> tuple[Publication, PublicationComment]:
    comment = await get_comment(session, comment_id)
    topic = await get_topic(session, comment.publication_id, lock=True)
    return topic, await get_comment(session, comment_id, lock=True)


class CommentTarget(ComplaintTarget):
    async def resolve(
        self, session: AsyncSession, target_id: UUID, reporter: User, settings: Settings
    ) -> TargetInfo:
        del settings
        comment = await get_comment(session, target_id)
        topic = await get_topic(session, comment.publication_id)
        section = await require_visible_topic(session, topic, reporter.id)
        if comment.status != PostStatus.PUBLISHED or comment.author_id is None:
            raise ProblemError(NOT_FOUND)
        return TargetInfo(
            comment.author_id, section.dormitory_id, section.faculty_id, True
        )

    async def moderation_target(
        self, session: AsyncSession, target_id: UUID
    ) -> TargetInfo:
        topic, comment = await lock_forum_comment(session, target_id)
        if topic.forum_section_id is None or comment.author_id is None:
            raise ProblemError(NOT_FOUND)
        section = await get_section(session, topic.forum_section_id)
        return TargetInfo(
            comment.author_id,
            section.dormitory_id,
            section.faculty_id,
            topic.status == PostStatus.PUBLISHED
            and comment.status == PostStatus.PUBLISHED,
        )

    async def hide(
        self, session: AsyncSession, target_id: UUID, actor_id: UUID | None, reason: str
    ) -> bool:
        del reason
        topic, comment = await lock_forum_comment(session, target_id)
        if (
            topic.status != PostStatus.PUBLISHED
            or comment.status != PostStatus.PUBLISHED
        ):
            return False
        comment.status = PostStatus.HIDDEN
        comment.hide_source = (
            PostHideSource.HEADMAN if actor_id else PostHideSource.AUTOMATIC
        )
        return True

    async def restore(
        self, session: AsyncSession, target_id: UUID, actor_id: UUID
    ) -> bool:
        del actor_id
        comment = await session.get(PublicationComment, target_id)
        if comment is None:
            return False
        _, comment = await lock_forum_comment(session, target_id)
        if comment.status != PostStatus.HIDDEN or comment.moderation_decision_id:
            return False
        comment.status = PostStatus.PUBLISHED
        comment.hide_source = None
        return True

    async def sanction(  # noqa: PLR0913, PLR0917 - moderation adapter contract
        self,
        session: AsyncSession,
        target_id: UUID,
        author_id: UUID,
        actor_id: UUID,
        decision: AuditRecord,
        settings: Settings,
    ) -> list[ModerationObligation]:
        del author_id, actor_id, settings
        _, comment = await lock_forum_comment(session, target_id)
        comment.status = PostStatus.HIDDEN
        comment.hide_source = PostHideSource.MODERATOR
        comment.moderation_decision_id = decision.id
        return []

    async def restore_sanction(
        self,
        session: AsyncSession,
        target_id: UUID,
        reviewer_id: UUID,
        decision_id: UUID,
    ) -> None:
        comment = await session.get(PublicationComment, target_id)
        if comment is None:
            return
        _, comment = await lock_forum_comment(session, target_id)
        if comment.moderation_decision_id != decision_id:
            return
        if comment.status == PostStatus.DELETED:
            decision = await session.get(AuditRecord, decision_id)
            before = (decision.before or {}) if decision else {}
            source = before.get("hide_source")
            comment.status = PostStatus.HIDDEN if source else PostStatus.PUBLISHED
            comment.hide_source = source
            comment.deleted_at = None
            previous = before.get("moderation_decision_id")
            comment.moderation_decision_id = UUID(previous) if previous else None
        else:
            comment.moderation_decision_id = None
            await self.restore(session, target_id, reviewer_id)


register_target(ComplaintTargetType.COMMENT, CommentTarget())
