"""Appeal submission, status and decision endpoints."""

from typing import Annotated
from uuid import UUID

from fastapi import Request
from pydantic import BaseModel, ConfigDict, StringConstraints
from sqlalchemy import select

from campus.core.audit import REASON_MAX_LENGTH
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
    Appeal,
    AppealOutcome,
    AppealTarget,
    appeal_source_decision,
    decide_appeal,
    file_appeal,
)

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


class AppealOutput(BaseModel):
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


class PanelAppealOutput(AppealOutput):
    source_actor_id: UUID | None
    source_occurred_at: Instant
    source_reason: str | None
    source_object_id: UUID | None


@router.post(
    "", status_code=201, responses={404: {"model": Problem}, 409: {"model": Problem}}
)
async def submit_appeal(
    data: AppealInput, session: DbSession, principal: CurrentUser
) -> AppealOutput:
    """Appeal one eligible decision affecting the signed-in user."""
    return AppealOutput.model_validate(
        await file_appeal(session, data.decision_id, principal.user_id, data.reason)
    )


@router.get("/{appeal_id}", responses={404: {"model": Problem}})
async def get_my_appeal(
    appeal_id: UUID, session: DbSession, principal: CurrentUser
) -> AppealOutput:
    """Read the filed appeal and its eventual outcome."""
    appeal = await session.scalar(
        select(Appeal).where(
            Appeal.id == appeal_id, Appeal.appellant_id == principal.user_id
        )
    )
    if appeal is None:
        raise ProblemError(NOT_FOUND)
    return AppealOutput.model_validate(appeal)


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
    return await paginate(
        session, query, page, AppealOutput, settings=request.app.state.settings
    )


@admin_router.get("/{appeal_id}", responses={404: {"model": Problem}})
async def get_panel_appeal(appeal_id: UUID, session: DbSession) -> PanelAppealOutput:
    """Read an appeal from the moderation panel."""
    appeal = await session.get(Appeal, appeal_id)
    if appeal is None:
        raise ProblemError(NOT_FOUND)
    source = await appeal_source_decision(
        session, appeal.decision_id, appeal.appellant_id
    )
    return PanelAppealOutput(
        **AppealOutput.model_validate(appeal).model_dump(),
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
    return AppealOutput.model_validate(
        await decide_appeal(
            session,
            appeal_id,
            reviewer_id=permissions.user_id,
            outcome=data.outcome,
            reason=data.reason,
            settings=request.app.state.settings,
        )
    )
