"""Appeal submission, status and decision endpoints."""

from datetime import datetime
from typing import Annotated, Any
from uuid import UUID

from fastapi import Request
from pydantic import BaseModel, ConfigDict, Field, StringConstraints
from sqlalchemy import select

from campus.core import clock
from campus.core.audit import REASON_MAX_LENGTH, AuditRecord, record_action
from campus.core.config import Settings
from campus.core.web import (
    CurrentUser,
    DbSession,
    Instant,
    Page,
    PageQuery,
    Problem,
    ProblemError,
    api_router,
    paginate,
    sort_by,
)
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import Permissions
from campus.modules.moderation.appeals import (
    COMPLAINT_DECISION_ACTION,
    Appeal,
    AppealOutcome,
    AppealTarget,
    appeal_source_decision,
    appeal_sources,
    decide_appeal,
    file_appeal,
    source_target,
)
from campus.modules.moderation.models import DisputeAction
from campus.modules.moderation.sla import ReviewTiming

router = api_router(prefix="/appeals", tags=["Appeals"])
admin_router = api_router(prefix="/appeals", tags=["Appeals"])

AppealReason = Annotated[
    str,
    StringConstraints(
        strip_whitespace=True, min_length=1, max_length=REASON_MAX_LENGTH
    ),
]


class AppealInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    decision_id: UUID
    reason: AppealReason


class AppealDecisionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    outcome: AppealOutcome
    reason: AppealReason
    dispute_action: DisputeAction | None = None


class AppealOutput(ReviewTiming):
    model_config = ConfigDict(from_attributes=True)

    id: UUID
    decision_id: UUID
    target: AppealTarget
    appellant_id: UUID
    reason: str
    created_at: Instant
    outcome: AppealOutcome | None
    decided_at: Instant | None
    decision_reason: str | None
    dispute_action: DisputeAction | None = None


class PanelAppealOutput(AppealOutput):
    reviewer_id: UUID | None = None
    source_actor_id: UUID | None
    source_occurred_at: Instant
    source_reason: str | None
    source_object_id: UUID | None


class _SourceRow(BaseModel):
    decision_id: UUID = Field(validation_alias="id")
    action: str
    object_type: str
    object_id: UUID | None
    occurred_at: Instant
    reason: str | None
    after: dict[str, Any] | None
    details: dict[str, Any] | None


class AppealSourceOutput(BaseModel):
    decision_id: UUID
    target: AppealTarget
    object_type: str
    object_id: UUID | None
    complaint_case_id: UUID | None = None
    occurred_at: Instant
    reason: str | None
    reason_codes: list[str] = Field(default_factory=list)
    block_ends_at: Instant | None = None
    dispute_action: DisputeAction | None = None
    has_appeal: bool = False
    my_appeal_id: UUID | None = None


def _source_of(
    row: _SourceRow, appeal: Appeal | None, user_id: UUID
) -> AppealSourceOutput:
    target = source_target(row.action)
    after = row.after or {}
    details = row.details or {}
    complaint_decision = row.action == COMPLAINT_DECISION_ACTION
    return AppealSourceOutput(
        decision_id=row.decision_id,
        target=target,
        object_type=details.get("target_type", row.object_type)
        if complaint_decision
        else row.object_type,
        object_id=details.get("target_id", row.object_id)
        if complaint_decision
        else row.object_id,
        complaint_case_id=row.object_id
        if complaint_decision
        else details.get("case_id"),
        occurred_at=row.occurred_at,
        reason=row.reason,
        reason_codes=details.get("reason_codes", []),
        block_ends_at=(
            after.get("ends_at") if target == AppealTarget.ACCOUNT_BLOCK else None
        ),
        dispute_action=(
            after.get("action") if target == AppealTarget.DISPUTE_RESOLUTION else None
        ),
        has_appeal=appeal is not None,
        my_appeal_id=appeal.id
        if appeal is not None and appeal.appellant_id == user_id
        else None,
    )


def _with_timing(
    appeal: AppealOutput, settings: Settings, now: datetime | None = None
) -> AppealOutput:
    return appeal.with_timing(
        appeal.created_at,
        appeal.decided_at,
        settings.appeal_target_time,
        now or clock.now(),
    )


@router.get("/decisions")
async def list_my_appeal_sources(
    request: Request, session: DbSession, principal: CurrentUser, page: PageQuery
) -> Page[AppealSourceOutput]:
    """Discover only the original appealable decisions affecting the caller."""
    query = sort_by(
        appeal_sources(principal.user_id),
        "-occurred_at",
        {"occurred_at": AuditRecord.occurred_at},
        AuditRecord.id,
    )
    rows = await paginate(
        session,
        query,
        page,
        _SourceRow,
        settings=request.app.state.settings,
        context=f"appeal-sources:{principal.user_id}",
    )
    appeals = {
        appeal.decision_id: appeal
        for appeal in await session.scalars(
            select(Appeal).where(
                Appeal.decision_id.in_([row.decision_id for row in rows.items])
            )
        )
    }
    return Page[AppealSourceOutput](
        items=[
            _source_of(row, appeals.get(row.decision_id), principal.user_id)
            for row in rows.items
        ],
        next_page=rows.next_page,
    )


@router.get("/decisions/{decision_id}", responses={404: {"model": Problem}})
async def get_my_appeal_source(
    decision_id: UUID, session: DbSession, principal: CurrentUser
) -> AppealSourceOutput:
    """Read an eligible decision without exposing reporters or private evidence."""
    source = await appeal_source_decision(session, decision_id, principal.user_id)
    appeal = await session.scalar(
        select(Appeal).where(Appeal.decision_id == decision_id)
    )
    return _source_of(
        _SourceRow.model_validate(source, from_attributes=True),
        appeal,
        principal.user_id,
    )


@router.post(
    "", status_code=201, responses={404: {"model": Problem}, 409: {"model": Problem}}
)
async def submit_appeal(
    data: AppealInput, request: Request, session: DbSession, principal: CurrentUser
) -> AppealOutput:
    """Appeal one eligible decision affecting the signed-in user."""
    appeal = await file_appeal(
        session, data.decision_id, principal.user_id, data.reason
    )
    return _with_timing(AppealOutput.model_validate(appeal), request.app.state.settings)


@router.get("/{appeal_id}", responses={404: {"model": Problem}})
async def get_my_appeal(
    appeal_id: UUID, request: Request, session: DbSession, principal: CurrentUser
) -> AppealOutput:
    """Read the filed appeal and its eventual outcome."""
    appeal = await session.scalar(
        select(Appeal).where(
            Appeal.id == appeal_id, Appeal.appellant_id == principal.user_id
        )
    )
    if appeal is None:
        raise ProblemError(NOT_FOUND)
    return _with_timing(AppealOutput.model_validate(appeal), request.app.state.settings)


@admin_router.get("")
async def list_pending_appeals(
    request: Request, session: DbSession, page: PageQuery
) -> Page[AppealOutput]:
    """List pending appeals, oldest first."""
    query = sort_by(
        select(Appeal).where(Appeal.outcome.is_(None)),
        "created_at",
        {"created_at": Appeal.created_at},
        Appeal.id,
    )
    settings = request.app.state.settings
    page_out = await paginate(session, query, page, AppealOutput, settings=settings)
    now = clock.now()
    return page_out.model_copy(
        update={
            "items": [_with_timing(appeal, settings, now) for appeal in page_out.items]
        }
    )


@admin_router.get("/{appeal_id}", responses={404: {"model": Problem}})
async def get_panel_appeal(
    appeal_id: UUID, request: Request, session: DbSession, permissions: Permissions
) -> PanelAppealOutput:
    """Read an appeal from the moderation panel."""
    appeal = await session.get(Appeal, appeal_id)
    if appeal is None:
        raise ProblemError(NOT_FOUND)
    source = await appeal_source_decision(
        session, appeal.decision_id, appeal.appellant_id
    )
    await record_action(
        session,
        actor_id=permissions.user_id,
        action="moderation.appeal.read",
        object_type="appeal",
        object_id=appeal_id,
        participant_ids=[appeal.appellant_id],
    )
    return PanelAppealOutput(
        **_with_timing(
            AppealOutput.model_validate(appeal), request.app.state.settings
        ).model_dump(),
        reviewer_id=appeal.reviewer_id,
        source_actor_id=source.actor_id,
        source_occurred_at=source.occurred_at,
        source_reason=source.reason,
        source_object_id=source.object_id,
    )


@admin_router.post(
    "/{appeal_id}/decision",
    responses={
        403: {"model": Problem},
        404: {"model": Problem},
        409: {"model": Problem},
    },
)
async def resolve_appeal(
    appeal_id: UUID,
    data: AppealDecisionInput,
    request: Request,
    session: DbSession,
    permissions: Permissions,
) -> AppealOutput:
    """Record a final decision by a reviewer other than the original actor."""
    settings = request.app.state.settings
    appeal = await decide_appeal(
        session,
        appeal_id,
        reviewer_id=permissions.user_id,
        outcome=data.outcome,
        reason=data.reason,
        settings=settings,
        dispute_action=data.dispute_action,
    )
    return _with_timing(AppealOutput.model_validate(appeal), settings)
