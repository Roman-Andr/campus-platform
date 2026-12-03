"""Apply account and content measures through the existing role guards."""

from typing import Annotated, Any
from uuid import UUID

from fastapi import Depends, Request
from pydantic import BaseModel, ConfigDict, StringConstraints
from sqlalchemy import select

from campus.core.audit import REASON_MAX_LENGTH
from campus.core.web import (
    DbSession,
    Instant,
    Page,
    PageQuery,
    Problem,
    api_router,
    paginate,
    sort_by,
)
from campus.modules.identity import AccountBlockInfo, Permissions, Role, require_roles
from campus.modules.listings import ObligationKind
from campus.modules.moderation.complaints import _advisory_lock, _open_case
from campus.modules.moderation.models import ComplaintTargetType, SanctionObligation
from campus.modules.moderation.sanctions import STAFF, block_account, hide_content
from campus.modules.moderation.targets import target_adapter

router = api_router(prefix="/moderation", tags=["moderation sanctions"])
admin_router = api_router(prefix="/sanctions", tags=["moderation sanctions"])

Reason = Annotated[
    str,
    StringConstraints(
        strip_whitespace=True, min_length=1, max_length=REASON_MAX_LENGTH
    ),
]
RESPONSES: dict[int | str, dict[str, Any]] = {
    403: {"model": Problem},
    404: {"model": Problem},
    409: {"model": Problem},
}


class HideInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    reason: Reason


class AccountBlockInput(HideInput):
    ends_at: Instant | None = None


class HideOutput(BaseModel):
    decision_id: UUID


class ObligationOutput(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: UUID
    decision_id: UUID
    listing_id: UUID
    interaction_id: UUID | None
    kind: ObligationKind


async def require_hide_scope(
    target_type: ComplaintTargetType,
    target_id: UUID,
    session: DbSession,
    permissions: Permissions,
) -> None:
    await _advisory_lock(session, f"complaint-target:{target_type.value}:{target_id}")
    await _open_case(session, target_type.value, target_id)
    target = await target_adapter(target_type.value).moderation_target(
        session, target_id
    )
    permissions.require_scope(
        dormitory_id=target.dormitory_id, faculty_id=target.faculty_id
    )


@router.post(
    "/content/{target_type}/{target_id}/hide",
    status_code=201,
    dependencies=[Depends(require_roles(Role.HEADMAN)), Depends(require_hide_scope)],
    responses=RESPONSES,
)
async def temporarily_hide_content(  # noqa: PLR0913, PLR0917 - sanction context
    target_type: ComplaintTargetType,
    target_id: UUID,
    data: HideInput,
    request: Request,
    session: DbSession,
    permissions: Permissions,
) -> HideOutput:
    """Hide content in the headman's area until a moderation decision."""
    audit = await hide_content(
        session,
        request.app.state.settings,
        permissions,
        target_type,
        target_id,
        data.reason,
        temporary=True,
    )
    return HideOutput(decision_id=audit.id)


@admin_router.post(
    "/content/{target_type}/{target_id}/hide", status_code=201, responses=RESPONSES
)
async def hide_moderation_content(  # noqa: PLR0913, PLR0917 - sanction context
    target_type: ComplaintTargetType,
    target_id: UUID,
    data: HideInput,
    request: Request,
    session: DbSession,
    permissions: Permissions,
) -> HideOutput:
    """Hide content and safely cancel its unfinished interactions."""
    audit = await hide_content(
        session,
        request.app.state.settings,
        permissions,
        target_type,
        target_id,
        data.reason,
        temporary=False,
    )
    return HideOutput(decision_id=audit.id)


@admin_router.post(
    "/accounts/{user_id}",
    status_code=201,
    responses={**RESPONSES, 503: {"model": Problem}},
)
async def block_moderation_account(
    user_id: UUID,
    data: AccountBlockInput,
    request: Request,
    session: DbSession,
    permissions: Permissions,
) -> AccountBlockInfo:
    """Block an account until the given instant, or indefinitely."""
    permissions.require_role(*STAFF)
    block = await block_account(
        session,
        request,
        user_id=user_id,
        actor_id=permissions.user_id,
        reason=data.reason,
        ends_at=data.ends_at,
    )
    return AccountBlockInfo.model_validate(block)


@admin_router.get("/{decision_id}/obligations")
async def get_sanction_obligations(
    decision_id: UUID, session: DbSession
) -> list[ObligationOutput]:
    """Read the preserved obligations that require moderator intervention."""
    rows = await session.scalars(
        select(SanctionObligation)
        .where(SanctionObligation.decision_id == decision_id)
        .order_by(SanctionObligation.listing_id, SanctionObligation.id)
    )
    return [ObligationOutput.model_validate(row) for row in rows]


@admin_router.get("/obligations")
async def list_sanction_obligations(
    request: Request, session: DbSession, page: PageQuery
) -> Page[ObligationOutput]:
    """List sanction obligations for manual review, oldest first."""
    query = sort_by(
        select(SanctionObligation),
        "created_at",
        {"created_at": SanctionObligation.created_at},
        SanctionObligation.id,
    )
    return await paginate(
        session, query, page, ObligationOutput, settings=request.app.state.settings
    )
