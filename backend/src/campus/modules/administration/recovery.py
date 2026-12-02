"""Administrator-assisted sign-in recovery for another account."""

from enum import StrEnum
from uuid import UUID

from fastapi import Depends, Request, Response
from pydantic import BaseModel, ConfigDict, EmailStr, Field, field_validator

from campus.core.audit import record_action
from campus.core.i18n import N_
from campus.core.web import (
    DbSession,
    Problem,
    ProblemError,
    ProblemType,
    api_router,
    request_locale,
)
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import (
    Permissions,
    Role,
    User,
    lock_official_lists,
    recover_login_email,
    require_roles,
    revoke_user_sessions,
)
from campus.modules.reputation import invalidate_recovered_device_keys

SELF_RECOVERY = ProblemType(
    "self_login_recovery", 403, N_("Administrators cannot recover their own login")
)
router = api_router(
    prefix="/users",
    tags=["administration"],
    dependencies=[Depends(require_roles(Role.ADMINISTRATOR))],
)


class RecoveryDocument(StrEnum):
    STUDENT_ID = "student_id"
    CAMPUS_PASS = "pass"  # noqa: S105 - document type


class LoginRecoveryInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    new_email: EmailStr
    replaced_email: EmailStr
    document_type: RecoveryDocument = Field(
        description="Document the administrator checked in person."
    )

    @field_validator("new_email", "replaced_email")
    @classmethod
    def normalize_email(cls, value: str) -> str:
        return value.lower()


@router.post(
    "/{user_id}/login-recovery",
    status_code=204,
    responses={
        403: {
            "model": Problem,
            "description": "An administrator other than the user is required.",
        },
        404: {
            "model": Problem,
            "description": "No such user or address on the account.",
        },
        409: {
            "model": Problem,
            "description": "The new address is in use or is the replaced address.",
        },
        422: {
            "model": Problem,
            "description": "Invalid request, address domain or reused Idempotency-Key.",
        },
    },
)
async def recover_login(
    user_id: UUID,
    data: LoginRecoveryInput,
    request: Request,
    session: DbSession,
    permissions: Permissions,
) -> Response:
    """Recover the user's login after checking their document in person."""
    if user_id == permissions.user_id:
        raise ProblemError(SELF_RECOVERY)
    settings = request.app.state.settings
    if settings.affiliation_list_secret is not None:
        await lock_official_lists(session)
    user = await session.get(User, user_id, with_for_update=True)
    if user is None:
        raise ProblemError(NOT_FOUND)

    await recover_login_email(
        session,
        user,
        new_email=data.new_email,
        replaced_email=data.replaced_email,
        locale=request_locale(request),
        settings=settings,
    )
    await record_action(
        session,
        actor_id=permissions.user_id,
        action="identity.login_recovered",
        object_type="user",
        object_id=user_id,
        participant_ids=[user_id],
        details={"document_type": data.document_type.value},
    )
    await revoke_user_sessions(request, session, user_id)
    await invalidate_recovered_device_keys(session, user_id)
    return Response(status_code=204)
