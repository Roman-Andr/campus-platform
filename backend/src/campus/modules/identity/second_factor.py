"""TOTP second factor of moderators and administrators (specification,
5.1.1, module 1, item 10; module 10, item 1; 5.5.4; Appendix 4).

Flow of the web panel. A moderator or administrator signs in with an
e-mail code from the ``admin`` client platform and gets a web panel session
(:mod:`campus.modules.identity.panel`) that has not passed the second
factor yet. Without a connected second factor they start the enrollment —
a fresh secret and its ``otpauth://`` URI for a QR code — and confirm it
with the first code; the confirmation returns the recovery codes once and
passes the second factor for the session. Later sign-ins pass it with a
TOTP code or a recovery code. Recovery codes are reissued with a current
TOTP code. Only then do ``/admin/...`` routes open.

Storage. The secret is sealed with ``CAMPUS_SECOND_FACTOR_ENCRYPTION_KEYS``
(:mod:`campus.core.sealing`) and bound to the user; recovery codes are kept
only as HMACs under the authentication key, each with its use time. The
API returns a secret and recovery codes only in the response that creates
them; an idempotent replay returns that same stored (encrypted) response
and issues nothing new.

Attempts. Wrong TOTP and recovery codes share one counter per user. Each
check is counted in a transaction of its own before the code is compared,
so failed requests still count and concurrent guesses cannot exceed the
limit; reaching ``CAMPUS_SECOND_FACTOR_MAX_ATTEMPTS`` locks input for
``CAMPUS_SECOND_FACTOR_LOCKOUT``, an accepted code resets the counter. An
accepted TOTP code records its time step, and a code of the same or an
older step is rejected.

Reset. Another administrator resets the second factor of a user who lost
the authenticator: the secret and recovery codes are deleted, the user's
web panel sessions are revoked, and the reset is written to the journal of
administrator actions. Nobody resets their own second factor.

Lock order: user row, sessions, second factor row.
"""

import hmac
import math
import re
import secrets
from datetime import datetime
from typing import Any
from uuid import UUID

import pyotp
from fastapi import Depends, Request, Response
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import delete, func, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.audit import record_action
from campus.core.config import ClientPlatform, Settings, encryption_key
from campus.core.i18n import N_
from campus.core.sealing import Keyring
from campus.core.web import DbSession, Problem, ProblemError, ProblemType, api_router
from campus.core.web.auth import digest
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity.models import RecoveryCode, SecondFactor, Session, User
from campus.modules.identity.panel import SECOND_FACTOR_REQUIRED, PanelSession
from campus.modules.identity.roles import Permissions, Role, require_roles
from campus.modules.identity.sessions import revoke_sessions

RESET = "identity.second_factor.reset"
TOTP_PATTERN = re.compile(r"[0-9]{6}")
# Recovery codes: ten characters without look-alikes (~49 bits), shown as
# two groups of five; case, spaces and hyphens are ignored on input.
RECOVERY_ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789"
RECOVERY_LENGTH = 10
RECOVERY_PATTERN = re.compile(f"[{RECOVERY_ALPHABET}]{{{RECOVERY_LENGTH}}}")

SECOND_FACTOR_ENROLLED = ProblemType(
    "second_factor_enrolled",
    409,
    N_("Second factor already connected"),
    N_("The second factor is already connected."),
)
SECOND_FACTOR_NOT_ENROLLED = ProblemType(
    "second_factor_not_enrolled",
    409,
    N_("Second factor not connected"),
    N_("Connect the second factor first."),
)
SECOND_FACTOR_CODE_INVALID = ProblemType(
    "second_factor_code_invalid",
    400,
    N_("Invalid code"),
    N_("The code is wrong or has already been used."),
)
SECOND_FACTOR_LOCKED = ProblemType(
    "second_factor_locked",
    429,
    N_("Too many attempts"),
    N_("Code input is locked for a while after too many wrong codes."),
)
SECOND_FACTOR_RESET_SELF = ProblemType(
    "second_factor_reset_self",
    403,
    N_("Cannot reset own second factor"),
    N_("Another administrator must reset your second factor."),
)
SECOND_FACTOR_NOT_FOUND = ProblemType(
    "second_factor_not_found",
    404,
    N_("Second factor not found"),
    N_("The user has no second factor to reset."),
)


def _problem(description: str) -> dict[str, Any]:
    return {"model": Problem, "description": description}


router = api_router(
    prefix="/auth/second-factor",
    tags=["Second factor"],
    # Router dependencies run before the endpoint's: the role comes first.
    dependencies=[Depends(require_roles(Role.MODERATOR, Role.ADMINISTRATOR))],
    responses={
        401: _problem(
            "Invalid credentials or the web panel session ended"
            " (unauthorized, panel_session_expired)."
        ),
        403: _problem(
            "Not a moderator or administrator (forbidden) or not a web panel"
            " session (panel_session_required)."
        ),
    },
)
admin_router = api_router(
    prefix="/users",
    tags=["administration"],
    dependencies=[Depends(require_roles(Role.ADMINISTRATOR))],
    responses={
        403: _problem(
            "Administrator role required (forbidden) or own second factor"
            " (second_factor_reset_self)."
        )
    },
)
CODE_RESPONSES: dict[int | str, dict[str, Any]] = {
    400: _problem("Wrong or already used code (second_factor_code_invalid)."),
    429: _problem(
        "Code input locked after too many wrong codes (second_factor_locked);"
        " Retry-After is in seconds."
    ),
}


class TotpInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    code: str = Field(
        pattern=TOTP_PATTERN.pattern, description="Six digits of the app."
    )


class CodeInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    code: str = Field(
        min_length=6,
        max_length=32,
        description="Six digits of the authenticator app or a recovery code.",
        examples=["123456", "abcde-fghjk"],
    )


class SecondFactorStatus(BaseModel):
    enrolled: bool = Field(description="The second factor is connected.")
    passed: bool = Field(
        description="The current web panel session passed the second factor."
    )
    recovery_codes_left: int = Field(description="Unused recovery codes.")


class Enrollment(BaseModel):
    secret: str = Field(description="Base32 TOTP secret for manual entry.")
    otpauth_uri: str = Field(description="otpauth:// URI to show as a QR code.")


class RecoveryCodes(BaseModel):
    codes: list[str] = Field(
        description="One-time recovery codes; shown only in this response."
    )


def _keyring(request: Request) -> Keyring:
    keyring: Keyring | None = getattr(request.app.state, "second_factor_keyring", None)
    if keyring is None:
        settings: Settings = request.app.state.settings
        keys = settings.second_factor_encryption_keys
        if not keys:
            raise RuntimeError("CAMPUS_SECOND_FACTOR_ENCRYPTION_KEYS is required")
        keyring = Keyring([encryption_key(key) for key in keys])
        request.app.state.second_factor_keyring = keyring
    return keyring


def _associated_data(user_id: UUID) -> bytes:
    return b"identity_second_factor\0" + user_id.bytes


def _secret(request: Request, factor: SecondFactor) -> str:
    return (
        _keyring(request)
        .open(factor.secret_sealed, _associated_data(factor.user_id))
        .decode()
    )


def match_totp(
    secret: str, code: str, now: datetime, window: int, last_step: int | None
) -> int | None:
    """The time step of ``code`` within ``window`` steps of ``now``.

    Steps up to ``last_step`` are skipped: their codes were used already.
    """
    totp = pyotp.TOTP(secret)
    current = totp.timecode(now)
    match = None
    for step in range(current - window, current + window + 1):
        if last_step is not None and step <= last_step:
            continue
        # Compare every candidate to keep the time independent of the match.
        if hmac.compare_digest(totp.generate_otp(step), code) and match is None:
            match = step
    return match


def _recovery_hash(settings: Settings, user_id: UUID, code: str) -> str:
    return digest(settings, f"recovery:{user_id}:{code}")


def _normalize_recovery(code: str) -> str:
    return re.sub(r"[\s-]", "", code).lower()


async def _issue_recovery_codes(
    session: AsyncSession, settings: Settings, user_id: UUID
) -> list[str]:
    """Replace the user's recovery codes; return the new ones once."""
    await session.execute(delete(RecoveryCode).where(RecoveryCode.user_id == user_id))
    codes: list[str] = []
    while len(codes) < settings.second_factor_recovery_codes:
        code = "".join(
            secrets.choice(RECOVERY_ALPHABET) for _ in range(RECOVERY_LENGTH)
        )
        if code not in codes:
            codes.append(code)
    session.add_all(
        RecoveryCode(user_id=user_id, code_hash=_recovery_hash(settings, user_id, code))
        for code in codes
    )
    await session.flush()
    half = RECOVERY_LENGTH // 2
    return [f"{code[:half]}-{code[half:]}" for code in codes]


async def count_attempt(request: Request, user_id: UUID, *, confirmed: bool) -> None:
    """Count a code check in its own committed transaction, or refuse it."""
    settings: Settings = request.app.state.settings
    async with request.app.state.session_factory() as session, session.begin():
        factor = await session.scalar(
            select(SecondFactor)
            .where(SecondFactor.user_id == user_id)
            .with_for_update()
        )
        if factor is None or (confirmed and factor.confirmed_at is None):
            raise ProblemError(SECOND_FACTOR_NOT_ENROLLED)
        if not confirmed and factor.confirmed_at is not None:
            raise ProblemError(SECOND_FACTOR_ENROLLED)
        now = clock.now()
        if factor.locked_until is not None:
            if factor.locked_until > now:
                retry = max(1, math.ceil((factor.locked_until - now).total_seconds()))
                raise ProblemError(
                    SECOND_FACTOR_LOCKED, headers={"Retry-After": str(retry)}
                )
            factor.failed_attempts = 0
            factor.locked_until = None
        factor.failed_attempts += 1
        if factor.failed_attempts >= settings.second_factor_max_attempts:
            # Locked in advance: an accepted code lifts it with the counter.
            factor.locked_until = now + settings.second_factor_lockout


async def _locked_factor(session: AsyncSession, user_id: UUID) -> SecondFactor:
    factor = await session.scalar(
        select(SecondFactor)
        .where(SecondFactor.user_id == user_id)
        .with_for_update()
        .execution_options(populate_existing=True)
    )
    if factor is None:
        raise ProblemError(SECOND_FACTOR_NOT_ENROLLED)
    return factor


def _accept_totp(request: Request, factor: SecondFactor, code: str) -> bool:
    settings: Settings = request.app.state.settings
    step = match_totp(
        _secret(request, factor),
        code,
        clock.now(),
        settings.second_factor_valid_window,
        factor.last_used_step,
    )
    if step is None:
        return False
    factor.last_used_step = step
    return True


async def _accept_recovery(
    request: Request, session: AsyncSession, user_id: UUID, code: str
) -> bool:
    code = _normalize_recovery(code)
    if not RECOVERY_PATTERN.fullmatch(code):
        return False
    settings: Settings = request.app.state.settings
    used = await session.scalar(
        update(RecoveryCode)
        .where(
            RecoveryCode.user_id == user_id,
            RecoveryCode.code_hash == _recovery_hash(settings, user_id, code),
            RecoveryCode.used_at.is_(None),
        )
        .values(used_at=clock.now())
        .returning(RecoveryCode.id)
    )
    return used is not None


def _accepted(factor: SecondFactor) -> None:
    factor.failed_attempts = 0
    factor.locked_until = None


async def _check(
    request: Request, session: AsyncSession, user_id: UUID, code: str
) -> SecondFactor:
    await count_attempt(request, user_id, confirmed=True)
    factor = await _locked_factor(session, user_id)
    if TOTP_PATTERN.fullmatch(code):
        accepted = _accept_totp(request, factor, code)
    else:
        accepted = await _accept_recovery(request, session, user_id, code)
    if not accepted:
        raise ProblemError(SECOND_FACTOR_CODE_INVALID)
    _accepted(factor)
    return factor


@router.get("")
async def second_factor_status(
    session: DbSession, device: PanelSession
) -> SecondFactorStatus:
    """Whether the second factor is connected and passed in this session."""
    confirmed = await session.scalar(
        select(SecondFactor.confirmed_at).where(SecondFactor.user_id == device.user_id)
    )
    left = await session.scalar(
        select(func.count()).where(
            RecoveryCode.user_id == device.user_id, RecoveryCode.used_at.is_(None)
        )
    )
    return SecondFactorStatus(
        enrolled=confirmed is not None,
        passed=device.second_factor_at is not None,
        recovery_codes_left=int(left or 0),
    )


@router.post(
    "/enrollment",
    status_code=201,
    responses={409: _problem("Already connected (second_factor_enrolled).")},
)
async def start_enrollment(
    request: Request, session: DbSession, device: PanelSession
) -> Enrollment:
    """Issue a new secret to connect; replaces an unconfirmed one."""
    settings: Settings = request.app.state.settings
    user = await session.get(User, device.user_id)
    assert user is not None  # noqa: S101 - foreign key
    secret = pyotp.random_base32()
    sealed = _keyring(request).seal(secret.encode(), _associated_data(user.id))
    # The attempt counter and lock survive a restart of the enrollment.
    started = await session.scalar(
        insert(SecondFactor)
        .values(user_id=user.id, secret_sealed=sealed)
        .on_conflict_do_update(
            index_elements=[SecondFactor.user_id],
            set_={
                "secret_sealed": sealed,
                "last_used_step": None,
                "updated_at": clock.now(),
            },
            where=SecondFactor.confirmed_at.is_(None),
        )
        .returning(SecondFactor.id)
    )
    if started is None:
        raise ProblemError(SECOND_FACTOR_ENROLLED)
    return Enrollment(
        secret=secret,
        otpauth_uri=pyotp.TOTP(secret).provisioning_uri(
            name=user.email, issuer_name=settings.second_factor_issuer
        ),
    )


@router.post(
    "/enrollment/confirm",
    responses={
        **CODE_RESPONSES,
        409: _problem(
            "No enrollment started (second_factor_not_enrolled) or already"
            " connected (second_factor_enrolled)."
        ),
    },
)
async def confirm_enrollment(
    data: TotpInput, request: Request, session: DbSession, device: PanelSession
) -> RecoveryCodes:
    """Connect the second factor with its first code.

    Returns the recovery codes once and passes the second factor for the
    current session.
    """
    await count_attempt(request, device.user_id, confirmed=False)
    factor = await _locked_factor(session, device.user_id)
    if factor.confirmed_at is not None:
        raise ProblemError(SECOND_FACTOR_ENROLLED)
    if not _accept_totp(request, factor, data.code):
        raise ProblemError(SECOND_FACTOR_CODE_INVALID)
    _accepted(factor)
    now = clock.now()
    factor.confirmed_at = now
    device.second_factor_at = now
    codes = await _issue_recovery_codes(
        session, request.app.state.settings, device.user_id
    )
    return RecoveryCodes(codes=codes)


@router.post(
    "/verify",
    status_code=204,
    responses={
        **CODE_RESPONSES,
        409: _problem("Not connected (second_factor_not_enrolled)."),
    },
)
async def verify_second_factor(
    data: CodeInput, request: Request, session: DbSession, device: PanelSession
) -> Response:
    """Pass the second factor with a TOTP code or a recovery code."""
    await _check(request, session, device.user_id, data.code)
    device.second_factor_at = clock.now()
    return Response(status_code=204)


@router.post(
    "/recovery-codes",
    responses={
        **CODE_RESPONSES,
        403: _problem(
            "Not a moderator or administrator (forbidden), not a web panel"
            " session (panel_session_required) or the second factor not"
            " passed (second_factor_required)."
        ),
        409: _problem("Not connected (second_factor_not_enrolled)."),
    },
)
async def reissue_recovery_codes(
    data: TotpInput, request: Request, session: DbSession, device: PanelSession
) -> RecoveryCodes:
    """Replace the recovery codes; needs a current TOTP code."""
    if device.second_factor_at is None:
        raise ProblemError(SECOND_FACTOR_REQUIRED)
    await _check(request, session, device.user_id, data.code)
    codes = await _issue_recovery_codes(
        session, request.app.state.settings, device.user_id
    )
    return RecoveryCodes(codes=codes)


@admin_router.delete(
    "/{user_id}/second-factor",
    status_code=204,
    responses={
        404: _problem(
            "No such user (not_found) or no second factor (second_factor_not_found)."
        )
    },
)
async def reset_second_factor(
    user_id: UUID, request: Request, session: DbSession, context: Permissions
) -> Response:
    """Reset a user's second factor and end their web panel sessions."""
    if user_id == context.user_id:
        raise ProblemError(SECOND_FACTOR_RESET_SELF)
    # The user lock serializes with sign-in, so no session appears halfway.
    user = await session.scalar(
        select(User).where(User.id == user_id).with_for_update()
    )
    if user is None:
        raise ProblemError(NOT_FOUND)
    devices = (
        await session.scalars(
            select(Session)
            .where(
                Session.user_id == user_id,
                Session.platform == ClientPlatform.ADMIN,
                Session.revoked_at.is_(None),
            )
            .order_by(Session.id)
            .with_for_update()
        )
    ).all()
    factor = await session.scalar(
        select(SecondFactor).where(SecondFactor.user_id == user_id).with_for_update()
    )
    if factor is None:
        raise ProblemError(SECOND_FACTOR_NOT_FOUND)
    was_confirmed = factor.confirmed_at is not None
    await session.execute(delete(RecoveryCode).where(RecoveryCode.user_id == user_id))
    await session.delete(factor)
    await revoke_sessions(request, session, devices)
    await record_action(
        session,
        actor_id=context.user_id,
        action=RESET,
        object_type="user",
        object_id=user_id,
        participant_ids=[user_id],
        before={"enrolled": was_confirmed},
        after={"enrolled": False},
        details={"revoked_sessions": len(devices)},
    )
    return Response(status_code=204)
