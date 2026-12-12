"""Integrate page posts with reports, temporary hiding and appeals."""

from datetime import datetime
from uuid import UUID

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.audit import AuditRecord
from campus.core.config import Settings
from campus.core.web import ProblemError
from campus.core.web.problems import NOT_FOUND
from campus.modules.communities.service import moderation_page, reader_page
from campus.modules.identity import User
from campus.modules.listings import ModerationObligation
from campus.modules.moderation import (
    ComplaintCase,
    ComplaintCaseStatus,
    ComplaintTarget,
    ComplaintTargetType,
    TargetInfo,
    register_target,
)
from campus.modules.publications import (
    ForumSection,
    Page,
    PostHideSource,
    PostStatus,
    Publication,
    get_section,
    require_visible_topic,
)


def target_info(post: Publication, page: Page | ForumSection) -> TargetInfo:
    assert post.author_id is not None  # noqa: S101 - post placement constraint
    return TargetInfo(
        post.author_id,
        page.dormitory_id,
        page.faculty_id,
        post.status == PostStatus.PUBLISHED,
    )


async def _publication(
    session: AsyncSession, target_id: UUID, *, lock: bool = False
) -> Publication:
    post = await session.get(
        Publication, target_id, with_for_update=lock, populate_existing=lock
    )
    if post is None or post.author_id is None:
        raise ProblemError(NOT_FOUND)
    return post


class PublicationTarget(ComplaintTarget):
    async def resolve(
        self, session: AsyncSession, target_id: UUID, reporter: User, settings: Settings
    ) -> TargetInfo:
        del settings
        post = await _publication(session, target_id)
        if post.forum_section_id is not None:
            return target_info(
                post, await require_visible_topic(session, post, reporter.id)
            )
        if post.status != PostStatus.PUBLISHED or post.page_id is None:
            raise ProblemError(NOT_FOUND)
        return target_info(post, await reader_page(session, post.page_id, reporter.id))

    async def moderation_target(
        self, session: AsyncSession, target_id: UUID
    ) -> TargetInfo:
        post = await _publication(session, target_id, lock=True)
        if post.forum_section_id is not None:
            return target_info(post, await get_section(session, post.forum_section_id))
        assert post.page_id is not None  # noqa: S101 - post placement constraint
        return target_info(post, await moderation_page(session, post.page_id))

    async def hide(
        self, session: AsyncSession, target_id: UUID, actor_id: UUID | None, reason: str
    ) -> bool:
        del reason
        post = await _publication(session, target_id, lock=True)
        if post.status != PostStatus.PUBLISHED:
            return False
        post.status = PostStatus.HIDDEN
        post.hide_source = (
            PostHideSource.HEADMAN if actor_id else PostHideSource.AUTOMATIC
        )
        return True

    async def restore(
        self, session: AsyncSession, target_id: UUID, actor_id: UUID
    ) -> bool:
        del actor_id
        post = await session.get(Publication, target_id, with_for_update=True)
        if (
            post is None
            or post.status != PostStatus.HIDDEN
            or post.moderation_decision_id
        ):
            return False
        post.status = PostStatus.PUBLISHED
        post.hide_source = None
        return True

    async def sanction(  # noqa: PLR0913, PLR0917 - target adapter contract
        self,
        session: AsyncSession,
        target_id: UUID,
        author_id: UUID,
        actor_id: UUID,
        decision: AuditRecord,
        settings: Settings,
    ) -> list[ModerationObligation]:
        del author_id, actor_id, settings
        post = await _publication(session, target_id, lock=True)
        post.status = PostStatus.HIDDEN
        post.hide_source = PostHideSource.MODERATOR
        post.moderation_decision_id = decision.id
        return []

    async def restore_sanction(
        self,
        session: AsyncSession,
        target_id: UUID,
        reviewer_id: UUID,
        decision_id: UUID,
    ) -> None:
        post = await session.get(Publication, target_id, with_for_update=True)
        if post is None or post.moderation_decision_id != decision_id:
            return
        post.moderation_decision_id = None
        if post.status != PostStatus.DELETED:
            await self.restore(session, target_id, reviewer_id)
            return

        page = await session.get(Page, post.page_id) if post.page_id else None
        decision = await session.get(AuditRecord, decision_id)
        if (
            post.forum_section_id is None
            and (page is None or page.deleted_at is not None)
        ) or decision is None:
            return
        before = decision.before or {}
        previous = before.get("moderation_decision_id")
        source = before.get("hide_source")
        if source in (PostHideSource.HEADMAN, PostHideSource.AUTOMATIC):
            hidden_case = await session.scalar(
                select(ComplaintCase.id)
                .where(
                    ComplaintCase.target_type == ComplaintTargetType.PUBLICATION,
                    ComplaintCase.target_id == post.id,
                    ComplaintCase.status.in_(
                        (ComplaintCaseStatus.OPEN, ComplaintCaseStatus.UPHELD)
                    ),
                    ComplaintCase.hidden_at.is_not(None),
                )
                .limit(1)
            )
            if hidden_case is None:
                source = None
        post.status = PostStatus.HIDDEN if source else PostStatus.PUBLISHED
        post.hide_source = source
        post.moderation_decision_id = UUID(previous) if previous else None
        post.deleted_at = None
        if pin := before.get("pinned_until"):
            post.pinned_until = datetime.fromisoformat(pin)


register_target(ComplaintTargetType.PUBLICATION, PublicationTarget())
