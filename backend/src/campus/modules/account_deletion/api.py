"""The signed-in account's deletion request and its grace period."""

from fastapi import Request, Response
from pydantic import BaseModel, Field
from sqlalchemy import select

from campus.core import clock
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.web import (
    DbSession,
    Instant,
    Problem,
    ProblemError,
    ProblemType,
    api_router,
)
from campus.core.web.auth import CurrentUser
from campus.modules.account_deletion.service import deletion_obligations
from campus.modules.identity.models import User
from campus.modules.listings.anonymization import lock_deletion_listings

OUTSTANDING_OBLIGATIONS = ProblemType(
    "account_deletion_obligations",
    409,
    N_("Outstanding obligations prevent account deletion"),
)
router = api_router(prefix="/me/account-deletion", tags=["Account deletion"])


class AccountDeletionStatus(BaseModel):
    scheduled_at: Instant | None = Field(description="Earliest time of anonymization.")
    postponed: bool = Field(description="An outstanding obligation postponed deletion.")


def _status(user: User) -> AccountDeletionStatus:
    return AccountDeletionStatus(
        scheduled_at=user.deletion_due_at,
        postponed=user.deletion_due_at is not None
        and user.deletion_retry_at is not None,
    )


@router.get("")
async def get_my_account_deletion(
    response: Response, session: DbSession, principal: CurrentUser
) -> AccountDeletionStatus:
    response.headers["Cache-Control"] = "private, no-store"
    user = await session.get_one(User, principal.user_id)
    return _status(user)


@router.post(
    "",
    responses={
        409: {
            "model": Problem,
            "description": "Outstanding obligations. Each entry in errors carries the "
            "obligation code, the listing title and a pointer identifying the "
            "interaction or dispute.",
        },
    },
)
async def delete_my_account(
    request: Request, session: DbSession, principal: CurrentUser
) -> AccountDeletionStatus:
    user = (
        await session.scalars(
            select(User).where(User.id == principal.user_id).with_for_update()
        )
    ).one()
    if user.deletion_due_at is None:
        await lock_deletion_listings(session, user.id)
        obligations = await deletion_obligations(session, user.id)
        if obligations:
            raise ProblemError(OUTSTANDING_OBLIGATIONS, errors=obligations)
        settings: Settings = request.app.state.settings
        user.deletion_due_at = clock.now() + settings.account_deletion_delay
        user.deletion_retry_at = None
    return _status(user)


@router.delete("")
async def cancel_my_account_deletion(
    session: DbSession, principal: CurrentUser
) -> AccountDeletionStatus:
    user = await session.get_one(User, principal.user_id)
    user.deletion_due_at = None
    user.deletion_retry_at = None
    return _status(user)
