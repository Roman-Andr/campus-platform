"""Private balance and paged ledger for the authenticated account."""

from uuid import UUID

from fastapi import Request
from pydantic import BaseModel
from sqlalchemy import select

from campus.core.i18n import N_
from campus.core.web import (
    CurrentUser,
    DbSession,
    Instant,
    Page,
    PageQuery,
    ProblemError,
    ProblemType,
    api_router,
    paginate,
)
from campus.modules.points.models import OperationKind, PointAccount, PointOperation

router = api_router(prefix="/me", tags=["points"])
ACCOUNT_NOT_FOUND = ProblemType(
    "point_account_not_found", 404, N_("Point account not found")
)


class PointsBalance(BaseModel):
    balance: float
    reserved: float
    available: float


class PointsOperationOutput(BaseModel):
    id: UUID
    created_at: Instant
    kind: OperationKind
    interaction_id: UUID | None
    balance_delta: int
    reserved_delta: int


@router.get("/points")
async def get_my_points(session: DbSession, principal: CurrentUser) -> PointsBalance:
    """Read the signed-in user's balance, reserve and remaining available points."""
    account = await session.get(PointAccount, principal.user_id)
    if account is None:
        raise ProblemError(ACCOUNT_NOT_FOUND)
    return PointsBalance(
        balance=account.balance_units / 2,
        reserved=account.reserved_units / 2,
        available=(account.balance_units - account.reserved_units) / 2,
    )


@router.get("/points/operations")
async def get_my_point_operations(
    request: Request,
    session: DbSession,
    principal: CurrentUser,
    page: PageQuery,
) -> Page[PointsOperationOutput]:
    """Read the signed-in user's point journal. Deltas are in half-points."""
    return await paginate(
        session,
        select(PointOperation)
        .where(PointOperation.user_id == principal.user_id)
        .order_by(PointOperation.id.desc()),
        page,
        PointsOperationOutput,
        context=str(principal.user_id),
        settings=request.app.state.settings,
    )
