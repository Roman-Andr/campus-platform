"""Complaint case references for the administrator user card."""

from uuid import UUID

from pydantic import BaseModel, Field
from sqlalchemy import or_, select
from sqlalchemy.engine import Row
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import Bundle

from campus.core.config import Settings
from campus.core.web import Instant, Page, PageParams, paginate
from campus.modules.moderation.models import (
    Complaint,
    ComplaintCase,
    ComplaintCaseStatus,
    ComplaintTargetType,
)


class AdminUserComplaintCase(BaseModel):
    id: UUID = Field(description="Case ID for the separate complaint case API.")
    target_type: ComplaintTargetType
    status: ComplaintCaseStatus
    opened_at: Instant
    is_reporter: bool
    is_subject: bool


async def admin_user_complaint_cases(
    session: AsyncSession, user_id: UUID, page: PageParams, settings: Settings
) -> Page[AdminUserComplaintCase]:
    is_reporter = (
        select(Complaint.id)
        .where(Complaint.case_id == ComplaintCase.id, Complaint.reporter_id == user_id)
        .exists()
    )
    is_subject = ComplaintCase.author_id == user_id
    summary: Bundle[Row[object]] = Bundle(
        "case_summary",
        ComplaintCase.id,
        ComplaintCase.target_type,
        ComplaintCase.status,
        ComplaintCase.opened_at,
        is_reporter.label("is_reporter"),
        is_subject.label("is_subject"),
    )
    query = (
        select(summary)
        .select_from(ComplaintCase)
        .where(or_(is_reporter, is_subject))
        .order_by(ComplaintCase.opened_at.desc(), ComplaintCase.id.desc())
    )
    return await paginate(
        session,
        query,
        page,
        AdminUserComplaintCase,
        settings=settings,
        context=f"admin-user-complaints:{user_id}",
    )
