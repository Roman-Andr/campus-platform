"""Complainant, author and moderator APIs of complaints (#91).

Every signed-in user with a profile files complaints, whatever the account
type or role (specification, table of roles). The moderator queue and the
decision are limited to moderators and administrators by the protected
panel router. Attached chat messages are not returned here: moderators
read them through the audited evidence API of #92.
"""

from datetime import datetime
from decimal import Decimal
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import Depends, Query, Request, Response
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import Select, asc, desc, select
from sqlalchemy.orm import selectinload

from campus.core import clock
from campus.core.audit import record_action
from campus.core.config import Settings
from campus.core.web import (
    CurrentUser,
    DbSession,
    Instant,
    Page,
    PageQuery,
    api_router,
    paginate,
    request_locale,
    sort_by,
)
from campus.core.web.problems import (
    NOT_FOUND,
    Problem,
    ProblemError,
    ProblemResponse,
    problem_response,
)
from campus.modules.identity import Permissions, ProfiledUser, Role, require_roles
from campus.modules.moderation.complaints import (
    COMPLAINT_CASE_VERSION_CONFLICT,
    CaseDecision,
    CaseVersionConflictError,
    decide_case,
    file_complaint,
)
from campus.modules.moderation.models import (
    Complaint,
    ComplaintCase,
    ComplaintCaseStatus,
    ComplaintStatus,
    ComplaintTargetType,
    HideSource,
)
from campus.modules.moderation.sla import ReviewTiming

PROBLEMS: dict[int | str, dict[str, Any]] = {
    status: {"model": Problem} for status in (401, 403, 404, 409, 422, 429)
}

complaints_router = api_router(tags=["Complaints"], responses=PROBLEMS)
complaints_admin_router = api_router(
    prefix="/complaint-cases",
    tags=["Complaints admin"],
    dependencies=[Depends(require_roles(Role.MODERATOR, Role.ADMINISTRATOR))],
    responses=PROBLEMS,
)


class ComplaintInput(BaseModel):
    """One complaint about one object with a reason of the catalogue."""

    model_config = ConfigDict(extra="forbid")

    target_type: ComplaintTargetType
    target_id: UUID
    reason_id: UUID
    comment: str | None = Field(
        default=None,
        description="Optional details; the configured length limit applies.",
    )
    message_ids: list[UUID] = Field(
        default_factory=list,
        description=(
            "Further messages of the same chat attached to a message complaint;"
            " the reported message is always attached."
        ),
    )


class ComplaintOut(BaseModel):
    """The complainant's view: never the weight or other complainants."""

    model_config = ConfigDict(from_attributes=True, frozen=True)

    id: UUID
    case_id: UUID
    target_type: ComplaintTargetType
    target_id: UUID
    reason_id: UUID
    reason_code: str
    rules_clause: str
    comment: str | None
    status: ComplaintStatus
    message_ids: list[UUID]
    created_at: Instant
    reviewed_at: Instant | None


class AdminComplaintOut(ComplaintOut):
    """A complaint in the moderator's case view."""

    reporter_id: UUID
    reason_name_ru: str
    reason_name_en: str
    rules_document_id: UUID
    weight: Decimal


class ComplaintCaseOut(ReviewTiming):
    """A queue row; priority cases come first."""

    model_config = ConfigDict(from_attributes=True, frozen=True)

    id: UUID
    target_type: ComplaintTargetType
    target_id: UUID
    author_id: UUID
    status: ComplaintCaseStatus
    weight: Decimal
    priority: bool
    prioritized_at: Instant | None
    hidden_at: Instant | None
    auto_hidden_at: Instant | None = None
    hide_source: HideSource | None
    hidden_by_id: UUID | None
    opened_at: Instant
    decided_at: Instant | None
    decided_by_id: UUID | None
    version: int


class ComplaintCaseDetailOut(ComplaintCaseOut):
    decision_reason: str | None
    complaints: list[AdminComplaintOut]


class CaseDecisionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    version: int = Field(ge=1)
    decision: CaseDecision
    reason: str = Field(
        min_length=1,
        description="The justification recorded in the audit journal.",
    )


class HiddenReasonOut(BaseModel):
    code: str
    name: str
    rules_clause: str


class HiddenContentOut(BaseModel):
    """The author's own hidden content and why it is hidden."""

    case_id: UUID
    target_type: ComplaintTargetType
    target_id: UUID
    hidden_at: Instant
    source: HideSource
    reasons: list[HiddenReasonOut]


class HiddenContentList(BaseModel):
    items: list[HiddenContentOut]


def _complaint_query() -> Select[Complaint]:
    return select(Complaint).options(selectinload(Complaint.case))


async def _own_complaint(
    session: DbSession, complaint_id: UUID, user_id: UUID
) -> Complaint:
    complaint = await session.scalar(
        _complaint_query()
        .where(Complaint.id == complaint_id, Complaint.reporter_id == user_id)
        .execution_options(populate_existing=True)
    )
    if complaint is None:
        raise ProblemError(NOT_FOUND)
    return complaint


@complaints_router.post(
    "/complaints",
    status_code=201,
    responses={
        200: {
            "model": ComplaintOut,
            "description": "Existing complaint about the same open case.",
        }
    },
)
async def file_my_complaint(
    data: ComplaintInput,
    response: Response,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> ComplaintOut:
    """File a complaint about an object the caller can read.

    An object the caller cannot read is a 404. A repeated complaint about
    an object whose case is still open returns the first complaint with
    200 and adds no weight; ``Idempotency-Key`` replays the stored answer.
    """
    filed = await file_complaint(
        session,
        principal.user_id,
        data.target_type,
        data.target_id,
        data.reason_id,
        data.comment,
        data.message_ids,
        request.app.state.settings,
    )
    if not filed.created:
        response.status_code = 200
    complaint = await _own_complaint(session, filed.complaint.id, principal.user_id)
    return ComplaintOut.model_validate(complaint)


@complaints_router.get("/complaints")
async def list_my_complaints(
    request: Request,
    session: DbSession,
    principal: CurrentUser,
    page: PageQuery,
    order_by: Literal["created_at", "-created_at"] = "-created_at",
) -> Page[ComplaintOut]:
    """The caller's complaints, newest first by default."""
    query = _complaint_query().where(Complaint.reporter_id == principal.user_id)
    query = sort_by(query, order_by, {"created_at": Complaint.created_at}, Complaint.id)
    return await paginate(
        session,
        query,
        page,
        ComplaintOut,
        settings=request.app.state.settings,
        context="my-complaints",
    )


@complaints_router.get("/complaints/{complaint_id}")
async def get_my_complaint(
    complaint_id: UUID, session: DbSession, principal: CurrentUser
) -> ComplaintOut:
    """One complaint of the caller; somebody else's is a 404."""
    return ComplaintOut.model_validate(
        await _own_complaint(session, complaint_id, principal.user_id)
    )


@complaints_router.get("/me/hidden-content")
async def list_my_hidden_content(
    request: Request, response: Response, session: DbSession, principal: CurrentUser
) -> HiddenContentList:
    """The caller's content hidden until a decision, with the reasons.

    Complainants are never named; the reasons are the distinct reasons of
    the complaints in the request language.
    """
    locale = request_locale(request)
    response.headers["Content-Language"] = locale
    response.headers["Vary"] = "Accept-Language"
    cases = list(
        await session.scalars(
            select(ComplaintCase)
            .where(
                ComplaintCase.author_id == principal.user_id,
                ComplaintCase.status == ComplaintCaseStatus.OPEN,
                ComplaintCase.hidden_at.is_not(None),
            )
            .order_by(ComplaintCase.hidden_at.desc(), ComplaintCase.id)
            .limit(200)
        )
    )
    complaints = list(
        await session.scalars(
            select(Complaint)
            .where(Complaint.case_id.in_([case.id for case in cases]))
            .order_by(Complaint.reason_code, Complaint.created_at)
        )
    )
    items = []
    for case in cases:
        reasons: dict[str, HiddenReasonOut] = {}
        for complaint in complaints:
            if complaint.case_id == case.id and complaint.reason_code not in reasons:
                reasons[complaint.reason_code] = HiddenReasonOut(
                    code=complaint.reason_code,
                    name=complaint.reason_name_in(locale),
                    rules_clause=complaint.rules_clause,
                )
        assert case.hidden_at is not None  # noqa: S101 - filtered above
        assert case.hide_source is not None  # noqa: S101 - a database check
        items.append(
            HiddenContentOut(
                case_id=case.id,
                target_type=ComplaintTargetType(case.target_type),
                target_id=case.target_id,
                hidden_at=case.hidden_at,
                source=HideSource(case.hide_source),
                reasons=list(reasons.values()),
            )
        )
    return HiddenContentList(items=items)


def _queue_query(
    status: ComplaintCaseStatus | None,
    target_type: ComplaintTargetType | None,
    author_id: UUID | None,
) -> Select[ComplaintCase]:
    query = select(ComplaintCase)
    if status is not None:
        query = query.where(ComplaintCase.status == status)
    if target_type is not None:
        query = query.where(ComplaintCase.target_type == target_type)
    if author_id is not None:
        query = query.where(ComplaintCase.author_id == author_id)
    return query


@complaints_admin_router.get("")
async def admin_list_complaint_cases(  # noqa: PLR0913, PLR0917 - request filters
    request: Request,
    session: DbSession,
    page: PageQuery,
    status: Annotated[ComplaintCaseStatus | None, Query()] = ComplaintCaseStatus.OPEN,
    target_type: Annotated[ComplaintTargetType | None, Query()] = None,
    author_id: Annotated[UUID | None, Query()] = None,
) -> Page[ComplaintCaseOut]:
    """The queue: hidden and other priority cases first, then oldest first."""
    query = _queue_query(status, target_type, author_id).order_by(
        desc(ComplaintCase.auto_hidden_at.is_not(None)),
        desc(ComplaintCase.priority),
        asc(ComplaintCase.opened_at),
        asc(ComplaintCase.id),
    )
    settings = request.app.state.settings
    page_out = await paginate(
        session,
        query,
        page,
        ComplaintCaseOut,
        settings=settings,
        context=f"complaint-cases:{status}:{target_type}:{author_id}",
    )
    now = clock.now()
    return page_out.model_copy(
        update={
            "items": [_with_case_timing(case, settings, now) for case in page_out.items]
        }
    )


def _with_case_timing(
    case: ComplaintCaseOut, settings: Settings, now: datetime
) -> ComplaintCaseOut:
    return case.with_timing(
        case.auto_hidden_at or case.opened_at,
        case.decided_at,
        settings.complaint_target_time
        if case.auto_hidden_at is None
        else settings.auto_hide_target_time,
        now,
    )


async def _case_detail(
    session: DbSession, case_id: UUID, settings: Settings
) -> ComplaintCaseDetailOut:
    case = await session.get(ComplaintCase, case_id, populate_existing=True)
    if case is None:
        raise ProblemError(NOT_FOUND)
    complaints = await session.scalars(
        _complaint_query()
        .where(Complaint.case_id == case.id)
        .order_by(Complaint.created_at, Complaint.id)
    )
    summary = _with_case_timing(
        ComplaintCaseOut.model_validate(case), settings, clock.now()
    )
    return ComplaintCaseDetailOut(
        **summary.model_dump(),
        decision_reason=case.decision_reason,
        complaints=[
            AdminComplaintOut.model_validate(complaint) for complaint in complaints
        ],
    )


@complaints_admin_router.get("/{case_id}")
async def admin_get_complaint_case(
    case_id: UUID, request: Request, session: DbSession, permissions: Permissions
) -> ComplaintCaseDetailOut:
    """One case with every complaint, its weight and reason snapshot."""
    detail = await _case_detail(session, case_id, request.app.state.settings)
    await record_action(
        session,
        actor_id=permissions.user_id,
        action="moderation.complaint_case.read",
        object_type="complaint_case",
        object_id=case_id,
        participant_ids=[
            detail.author_id,
            *(item.reporter_id for item in detail.complaints),
        ],
    )
    return detail


@complaints_admin_router.post(
    "/{case_id}/decision", response_model=ComplaintCaseDetailOut
)
async def admin_decide_complaint_case(
    case_id: UUID,
    data: CaseDecisionInput,
    request: Request,
    session: DbSession,
    permissions: Permissions,
) -> ComplaintCaseDetailOut | ProblemResponse:
    """Uphold or dismiss every open complaint of the case once.

    Dismissing restores the content the case hid; both decisions update the
    complainants' weights. A stale version is a 409 with the current one.
    """
    try:
        await decide_case(
            session,
            case_id,
            permissions.user_id,
            data.decision,
            data.reason,
            data.version,
            request.app.state.settings,
        )
    except CaseVersionConflictError as error:
        return problem_response(
            request,
            COMPLAINT_CASE_VERSION_CONFLICT,
            params={"version": error.current_version},
            current_version=error.current_version,
        )
    return await _case_detail(session, case_id, request.app.state.settings)


__all__ = ["complaints_admin_router", "complaints_router"]
