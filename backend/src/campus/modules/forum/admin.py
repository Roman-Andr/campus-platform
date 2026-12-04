"""Panel routes for forum sections, topic flags and retained evidence."""

from uuid import UUID

from fastapi import Depends, Response
from pydantic import BaseModel, ConfigDict
from sqlalchemy import select

from campus.core import clock
from campus.core.audit import record_action
from campus.core.i18n import N_
from campus.core.web import DbSession, Instant, ProblemError, api_router
from campus.core.web.problems import NOT_FOUND
from campus.modules.forum.api import (
    Limit,
    Offset,
    SectionList,
    SectionOutput,
    TopicFlags,
    TopicList,
    TopicOutput,
    apply_topic_flags,
    topic_list,
)
from campus.modules.forum.moderation import lock_forum_comment
from campus.modules.identity import Permissions, Role, require_roles
from campus.modules.moderation import (
    CONTENT_REMOVE_ACTION,
    ComplaintCase,
    ComplaintCaseStatus,
    ComplaintTargetType,
    HideInput,
)
from campus.modules.notifications import notify
from campus.modules.publications import (
    CONFLICT,
    CommentVersion,
    CommunitySettings,
    ForumSection,
    PostStatus,
    Publication,
    PublicationComment,
    PublicationVersion,
    clean,
    delete_comment,
    get_section,
    get_topic,
    mark_deleted,
)
from campus.modules.university import Dormitory, Faculty

admin_router = api_router(prefix="/forum", tags=["Panel forum"])
admin_only = [Depends(require_roles(Role.ADMINISTRATOR))]
moderator_only = [Depends(require_roles(Role.MODERATOR))]


class SectionNames(BaseModel):
    model_config = ConfigDict(extra="forbid")
    name: str
    name_ru: str


class CreateSectionInput(SectionNames):
    dormitory_id: UUID | None = None
    faculty_id: UUID | None = None


class UpdateSectionInput(SectionNames):
    archived: bool = False


@admin_router.get("/sections")
async def panel_list_forum_sections(session: DbSession) -> SectionList:
    sections = await session.scalars(
        select(ForumSection).order_by(ForumSection.created_at, ForumSection.id)
    )
    return SectionList(
        items=[SectionOutput.model_validate(section) for section in sections]
    )


@admin_router.post("/sections", dependencies=admin_only, status_code=201)
async def panel_create_forum_section(
    data: CreateSectionInput,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
) -> SectionOutput:
    if data.dormitory_id and data.faculty_id:
        raise ProblemError(CONFLICT)
    if (
        data.dormitory_id and await session.get(Dormitory, data.dormitory_id) is None
    ) or (data.faculty_id and await session.get(Faculty, data.faculty_id) is None):
        raise ProblemError(NOT_FOUND)
    section = ForumSection(
        name=clean(data.name, settings.listing_title_max_length, required=True),
        name_ru=clean(data.name_ru, settings.listing_title_max_length, required=True),
        dormitory_id=data.dormitory_id,
        faculty_id=data.faculty_id,
    )
    session.add(section)
    await session.flush()
    await record_action(
        session,
        actor_id=actor.user_id,
        action="forum.section.create",
        object_type="forum_section",
        object_id=section.id,
    )
    return SectionOutput.model_validate(section)


@admin_router.put("/sections/{section_id}", dependencies=admin_only)
async def panel_update_forum_section(
    section_id: UUID,
    data: UpdateSectionInput,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
) -> SectionOutput:
    section = await session.get(ForumSection, section_id, with_for_update=True)
    if section is None:
        raise ProblemError(NOT_FOUND)
    section.name = clean(data.name, settings.listing_title_max_length, required=True)
    section.name_ru = clean(
        data.name_ru, settings.listing_title_max_length, required=True
    )
    section.archived = data.archived
    await record_action(
        session,
        actor_id=actor.user_id,
        action="forum.section.update",
        object_type="forum_section",
        object_id=section.id,
        after=data.model_dump(),
    )
    return SectionOutput.model_validate(section)


@admin_router.get("/sections/{section_id}/topics", dependencies=moderator_only)
async def panel_list_forum_topics(  # noqa: PLR0913, PLR0917 - pagination and request context
    section_id: UUID,
    session: DbSession,
    actor: Permissions,
    response: Response,
    offset: Offset = 0,
    limit: Limit = 30,
) -> TopicList:
    response.headers["Cache-Control"] = "private, no-store"
    await get_section(session, section_id)
    query = (
        select(Publication, ForumSection)
        .join(ForumSection)
        .where(
            ForumSection.id == section_id,
            Publication.status == PostStatus.PUBLISHED,
        )
    )
    return await topic_list(session, actor, query, offset, limit)


class SolvableReply(BaseModel):
    id: UUID
    body: str


class SolvableReplies(BaseModel):
    items: list[SolvableReply]


@admin_router.get("/topics/{topic_id}/solvable-replies", dependencies=moderator_only)
async def panel_list_solvable_replies(
    topic_id: UUID,
    session: DbSession,
    response: Response,
    offset: Offset = 0,
    limit: Limit = 30,
) -> SolvableReplies:
    topic = await get_topic(session, topic_id)
    if topic.status != PostStatus.PUBLISHED:
        raise ProblemError(NOT_FOUND)
    response.headers["Cache-Control"] = "private, no-store"
    replies = await session.scalars(
        select(PublicationComment)
        .where(
            PublicationComment.publication_id == topic_id,
            PublicationComment.status == PostStatus.PUBLISHED,
            PublicationComment.parent_id.is_(None),
        )
        .order_by(PublicationComment.created_at, PublicationComment.id)
        .offset(offset)
        .limit(limit)
    )
    return SolvableReplies(
        items=[SolvableReply(id=reply.id, body=reply.body or "") for reply in replies]
    )


@admin_router.patch("/topics/{topic_id}/flags", dependencies=moderator_only)
async def panel_set_forum_topic_flags(
    topic_id: UUID, data: TopicFlags, session: DbSession, actor: Permissions
) -> TopicOutput:
    topic = await get_topic(session, topic_id, lock=True)
    assert topic.forum_section_id is not None  # noqa: S101 - topic placement
    return await apply_topic_flags(
        session, topic, await get_section(session, topic.forum_section_id), actor, data
    )


class EvidenceRevision(BaseModel):
    body: str
    title: str | None = None
    replaced_at: Instant


class ForumEvidence(BaseModel):
    topic_id: UUID
    title: str | None
    body: str
    status: PostStatus
    versions: list[EvidenceRevision]


@admin_router.get("/cases/{case_id}/evidence")
async def read_forum_evidence(
    case_id: UUID,
    session: DbSession,
    actor: Permissions,
    settings: CommunitySettings,
    response: Response,
) -> ForumEvidence:
    response.headers["Cache-Control"] = "private, no-store"
    case = await session.get(ComplaintCase, case_id)
    if case is None:
        raise ProblemError(NOT_FOUND)
    cutoff = clock.now() - settings.publication_retention
    title = None
    if case.target_type == ComplaintTargetType.PUBLICATION:
        topic = await get_topic(session, case.target_id)
        item: Publication | PublicationComment = topic
        title = topic.title
        versions = [
            EvidenceRevision(body=row.body, title=row.title, replaced_at=row.created_at)
            for row in await session.scalars(
                select(PublicationVersion)
                .where(
                    PublicationVersion.publication_id == item.id,
                    PublicationVersion.created_at > cutoff,
                )
                .order_by(PublicationVersion.created_at.desc())
            )
        ]
    elif case.target_type == ComplaintTargetType.COMMENT:
        comment = await session.get(PublicationComment, case.target_id)
        if comment is None:
            raise ProblemError(NOT_FOUND)
        topic = await get_topic(session, comment.publication_id)
        item = comment
        versions = [
            EvidenceRevision(body=row.body, replaced_at=row.created_at)
            for row in await session.scalars(
                select(CommentVersion)
                .where(
                    CommentVersion.comment_id == item.id,
                    CommentVersion.created_at > cutoff,
                )
                .order_by(CommentVersion.created_at.desc())
            )
        ]
    else:
        raise ProblemError(NOT_FOUND)
    if item.body is None or any(
        deleted and deleted <= cutoff for deleted in (item.deleted_at, topic.deleted_at)
    ):
        raise ProblemError(NOT_FOUND)
    await record_action(
        session,
        actor_id=actor.user_id,
        action="forum.evidence.read",
        object_type="complaint_case",
        object_id=case_id,
        participant_ids=[case.author_id],
    )
    return ForumEvidence(
        topic_id=topic.id,
        title=title,
        body=item.body,
        status=PostStatus(item.status),
        versions=versions,
    )


@admin_router.delete("/cases/{case_id}/content", status_code=204)
async def panel_remove_forum_content(
    case_id: UUID, data: HideInput, session: DbSession, actor: Permissions
) -> None:
    case = await session.get(ComplaintCase, case_id)
    if case is None:
        raise ProblemError(NOT_FOUND)
    if case.status != ComplaintCaseStatus.UPHELD:
        raise ProblemError(CONFLICT)
    if case.target_type == ComplaintTargetType.PUBLICATION:
        item: Publication | PublicationComment = await get_topic(
            session, case.target_id, lock=True
        )
    elif case.target_type == ComplaintTargetType.COMMENT:
        _, item = await lock_forum_comment(session, case.target_id)
    else:
        raise ProblemError(NOT_FOUND)
    before: dict[str, object] = {
        "hide_source": item.hide_source,
        "moderation_decision_id": item.moderation_decision_id,
    }
    if isinstance(item, Publication):
        before["pinned_until"] = item.pinned_until
        mark_deleted(item)
    else:
        delete_comment(item)
    decision = await record_action(
        session,
        actor_id=actor.user_id,
        action=CONTENT_REMOVE_ACTION,
        object_type=case.target_type,
        object_id=item.id,
        participant_ids=[case.author_id],
        before=before,
        after={"status": PostStatus.DELETED},
        reason=data.reason,
    )
    item.moderation_decision_id = decision.id
    notify(
        session,
        {case.author_id},
        "moderation.hidden",
        {
            "decision_id": str(decision.id),
            "target_id": str(item.id),
            "target_type": case.target_type,
            "hidden": True,
            "reason": data.reason,
        },
        message=N_("A moderator removed your forum content."),
        event_id=decision.id,
    )
