"""E-mail code registration and sign-in; device-bound refresh rotation."""

import hashlib
import hmac
import json
import secrets
from datetime import datetime
from http.cookies import SimpleCookie
from typing import Annotated
from uuid import UUID

import jwt
from fastapi import Cookie, Depends, Header, Request, Response
from pydantic import BaseModel, ConfigDict, EmailStr, Field, field_validator
from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import ClientPlatform, Settings
from campus.core.i18n import N_, translate
from campus.core.mail import queue_email
from campus.core.web import (
    DbSession,
    Principal,
    Problem,
    ProblemError,
    ProblemType,
    api_router,
    replayed_response,
    request_locale,
)
from campus.core.web.auth import UNAUTHORIZED, CurrentUser, digest, rate_limit, secret
from campus.modules.identity.annual_status import record_corporate_confirmation
from campus.modules.identity.consents import (
    current_documents,
    record_decision,
    require_registration_consents,
)
from campus.modules.identity.models import (
    RefreshToken,
    Session,
    SignInActivity,
    SignInCode,
    User,
    UserEmail,
)
from campus.modules.identity.official_lists import (
    confirm_from_address,
    lock_official_lists,
)
from campus.modules.identity.panel import PANEL_SESSION_REQUIRED, panel_session_expired
from campus.modules.identity.profile import UserOutput, check_name, user_output
from campus.modules.identity.registration_guard import (
    claim_registration_guard,
    find_registration_guard,
)
from campus.modules.identity.restrictions import (
    ACCOUNT_BLOCKED,
    AccountBlockInfo,
    active_block,
)
from campus.modules.identity.roles import FORBIDDEN
from campus.modules.identity.sessions import revoke_sessions
from campus.modules.identity.telegram import (
    MAX_INIT_DATA_LENGTH,
    TELEGRAM_REPLAYED,
    TelegramLaunch,
    TelegramLaunchInput,
    consume_telegram_launch,
    link_telegram,
    lock_linked_telegram_user,
    validate_telegram_launch,
)
from campus.modules.points import open_account
from campus.modules.university import EmailDomain

EMAIL_CONFLICT = ProblemType("email_conflict", 409, N_("E-mail address already in use"))
CODE_INVALID = ProblemType("sign_in_code_invalid", 401, N_("Invalid sign-in code"))
CODE_EXPIRED = ProblemType(
    "sign_in_code_expired", 401, N_("Sign-in code expired or already used")
)
ATTEMPTS_EXCEEDED = ProblemType(
    "sign_in_code_attempts_exceeded", 401, N_("Sign-in attempts exceeded")
)
REGISTRATION_REQUIRED = ProblemType(
    "registration_required", 422, N_("First and last names are required")
)
REFRESH_INVALID = ProblemType("refresh_token_invalid", 401, N_("Invalid refresh token"))
REFRESH_TOKEN_MAX_LENGTH = 256
PANEL_COOKIE = "__Secure-campus-panel-refresh"
PANEL_COOKIE_PATH = "/api/v1/auth/panel"
WEB_COOKIE = "__Secure-campus-web-refresh"
WEB_COOKIE_PATH = "/api/v1/auth/web"
COOKIE_HEADERS = {
    "Set-Cookie": {
        "description": "Refresh cookie (Secure, HttpOnly, SameSite=Strict).",
        "schema": {"type": "string"},
    },
    "Cache-Control": {"description": "Always no-store.", "schema": {"type": "string"}},
}
PANEL_FORBIDDEN_RESPONSE = {
    "model": Problem,
    "description": "A trusted Origin and the admin client platform are required.",
}
WEB_FORBIDDEN_RESPONSE = {
    "model": Problem,
    "description": "An allowed Origin and the web client platform are required.",
}
COOKIE_PLATFORMS = (ClientPlatform.ADMIN, ClientPlatform.WEB)
MAIL_SUBJECT = N_("Your Campus sign-in code")
CONFIRM_SUBJECT = N_("Your Campus e-mail confirmation code")
CONFIRM_TEXT = N_(
    "Confirm your e-mail address with code: {code}. It expires in {minutes} minutes."
)
MAIL_TEXT = N_("Your sign-in code: {code}. It expires in {minutes} minutes.")
router = api_router(
    prefix="/auth",
    tags=["Authentication"],
    responses={
        401: {
            "model": Problem,
            "description": "Missing, invalid, expired or revoked credentials.",
        },
        429: {
            "model": Problem,
            "description": "Rate limit exceeded; Retry-After is in seconds.",
        },
    },
)


class EmailInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    email: EmailStr

    @field_validator("email")
    @classmethod
    def normalize_email(cls, value: str) -> str:
        return value.lower()


class SignInInput(EmailInput):
    accepted_document_ids: list[UUID] = Field(
        default_factory=list,
        description="Current document IDs explicitly accepted at registration; "
        "send cross-border consent separately in cross_border_document_id.",
    )
    cross_border_document_id: UUID | None = Field(
        default=None,
        description="Optional separate consent to this current "
        "cross-border document version.",
    )
    code: str = Field(pattern=r"^[0-9]{6}$")
    device_id: UUID
    device_name: str | None = Field(default=None, min_length=1, max_length=100)
    first_name: str | None = Field(default=None, min_length=1, max_length=100)
    last_name: str | None = Field(default=None, min_length=1, max_length=100)

    @field_validator("first_name", "last_name")
    @classmethod
    def validate_name(cls, value: str | None) -> str | None:
        return None if value is None else check_name(value)


class PanelDeviceInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    device_id: UUID


class RefreshInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    refresh_token: str = Field(min_length=1, max_length=REFRESH_TOKEN_MAX_LENGTH)
    device_id: UUID


class Tokens(BaseModel):
    access_token: str
    refresh_token: str
    token_type: str = "bearer"  # noqa: S105 - OAuth token type
    expires_in: int
    user: UserOutput
    account_block: AccountBlockInfo | None = None


class PanelTokens(BaseModel):
    access_token: str
    token_type: str = "bearer"  # noqa: S105 - OAuth token type
    expires_in: int
    user: UserOutput


class WebTokens(PanelTokens):
    account_block: AccountBlockInfo | None = None


class WebDeviceInput(PanelDeviceInput):
    pass


class WebSignInInput(SignInInput):
    telegram_init_data: str | None = Field(
        default=None, min_length=1, max_length=MAX_INIT_DATA_LENGTH
    )


class WebRefreshInput(WebDeviceInput):
    telegram_init_data: str | None = Field(
        default=None,
        min_length=1,
        max_length=MAX_INIT_DATA_LENGTH,
        description="Scope launch recovery to the linked Telegram account.",
    )


class TelegramSignInInput(TelegramLaunchInput):
    device_id: UUID


WebCookie = Annotated[str | None, Cookie(alias=WEB_COOKIE)]
PanelCookie = Annotated[str | None, Cookie(alias=PANEL_COOKIE)]


async def require_panel_origin(
    request: Request,
    origin: Annotated[
        str | None, Header(description="Browser origin of the admin panel.")
    ] = None,
) -> None:
    settings: Settings = request.app.state.settings
    same_origin = f"{request.url.scheme}://{request.url.netloc}"
    if (
        request.headers["X-Client-Platform"] != ClientPlatform.ADMIN
        or len(request.headers.getlist("origin")) != 1
        or origin is None
        or origin == "null"
        or (origin != same_origin and origin not in settings.panel_allowed_origins)
    ):
        raise ProblemError(FORBIDDEN)


async def require_web_origin(
    request: Request,
    origin: Annotated[
        str | None, Header(description="Browser origin of the student web app.")
    ] = None,
) -> None:
    settings: Settings = request.app.state.settings
    if (
        request.headers["X-Client-Platform"] != ClientPlatform.WEB
        or len(request.headers.getlist("origin")) != 1
        or origin not in settings.web_allowed_origins
    ):
        raise ProblemError(FORBIDDEN)


async def require_json_sign_in(request: Request) -> None:
    platform = request.headers["X-Client-Platform"]
    if platform == ClientPlatform.ADMIN:
        raise ProblemError(PANEL_SESSION_REQUIRED)
    if platform == ClientPlatform.WEB:
        raise ProblemError(FORBIDDEN)


def token_hash(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


async def check_token_replay(session: DbSession) -> None:
    """Replay issued credentials only while their session is still active."""
    replay = replayed_response()
    if replay is None:
        return
    credentials = json.loads(bytes(replay.body))
    device = await session.scalar(
        select(Session)
        .join(RefreshToken, RefreshToken.session_id == Session.id)
        .where(
            RefreshToken.token_hash == token_hash(credentials["refresh_token"]),
            Session.revoked_at.is_(None),
            Session.platform.not_in(COOKIE_PLATFORMS),
        )
        .with_for_update(of=Session)
    )
    if device is None:
        raise ProblemError(UNAUTHORIZED, headers={"WWW-Authenticate": "Bearer"})
    await update_replayed_block(session, replay, credentials, device.user_id)


async def update_replayed_block(
    session: DbSession, replay: Response, credentials: dict[str, object], user_id: UUID
) -> None:
    block = await active_block(session, user_id)
    block_info = (
        AccountBlockInfo.model_validate(block).model_dump(mode="json")
        if (block is not None)
        else None
    )
    if credentials.get("account_block") != block_info:
        credentials["account_block"] = block_info
        replay.body = json.dumps(credentials).encode()
        replay.headers["content-length"] = str(len(replay.body))


@router.post("/sign-in-codes", status_code=202)
async def request_sign_in_code(
    data: EmailInput, request: Request, session: DbSession
) -> None:
    await rate_limit(request, data.email)
    domain = await session.scalar(
        select(EmailDomain).where(
            EmailDomain.domain == data.email.rpartition("@")[2], EmailDomain.active
        )
    )
    user = await lock_sign_in_account(session, data.email)
    if domain is None and user is None:
        return
    await send_code(
        data.email, request, session, user_id=user.id if user is not None else None
    )


async def lock_sign_in_account(session: AsyncSession, email: str) -> User | None:
    """Serialize a linked address's sign-in with account recovery."""
    user = await session.scalar(
        select(User)
        .join(UserEmail, UserEmail.user_id == User.id)
        .where(UserEmail.email == email)
        .with_for_update(of=User)
    )
    # The join may have seen the address before waiting on the account lock.
    if user is not None and not await session.scalar(
        select(UserEmail.id).where(
            UserEmail.email == email, UserEmail.user_id == user.id
        )
    ):
        return None
    return user


async def _record_sign_in_status(
    session: AsyncSession, user: User, email: str, domain: EmailDomain | None
) -> None:
    if domain is not None and await session.scalar(
        select(UserEmail.id).where(
            UserEmail.user_id == user.id,
            UserEmail.email == email,
            UserEmail.kind == "corporate",
        )
    ):
        await record_corporate_confirmation(session, user, domain.account_type)


async def send_code(
    email: str,
    request: Request,
    session: DbSession,
    *,
    purpose: str = "sign_in",
    user_id: UUID | None = None,
) -> None:
    settings: Settings = request.app.state.settings
    code = f"{secrets.randbelow(1_000_000):06d}"
    values = {
        "email": email,
        "purpose": purpose,
        "user_id": user_id,
        "code_hash": digest(settings, email + ":" + code),
        "expires_at": clock.now() + settings.sign_in_code_ttl,
        "attempts": 0,
        "consumed_at": None,
    }
    await session.execute(
        insert(SignInCode)
        .values(**values)
        .on_conflict_do_update(
            constraint="uq_identity_sign_in_code_email_purpose_user_id",
            set_={**values, "updated_at": clock.now()},
        )
    )
    locale = request_locale(request)
    queue_email(
        session,
        to=email,
        subject=translate(
            MAIL_SUBJECT if purpose == "sign_in" else CONFIRM_SUBJECT, locale
        ),
        text=translate(
            MAIL_TEXT if purpose == "sign_in" else CONFIRM_TEXT,
            locale,
            code=code,
            minutes=int(settings.sign_in_code_ttl.total_seconds() // 60),
        ),
    )


async def count_attempt(
    request: Request,
    email: str,
    *,
    purpose: str = "sign_in",
    user_id: UUID | None = None,
) -> tuple[UUID, str]:
    """Commit attempts even when the outer request transaction rolls back."""
    settings: Settings = request.app.state.settings
    async with request.app.state.session_factory() as session, session.begin():
        challenge = await session.scalar(
            select(SignInCode)
            .where(
                SignInCode.email == email,
                SignInCode.purpose == purpose,
                SignInCode.user_id == user_id,
            )
            .with_for_update()
        )
        if (
            challenge is None
            or challenge.purpose != purpose
            or challenge.user_id != user_id
            or challenge.consumed_at
            or challenge.expires_at <= clock.now()
        ):
            raise ProblemError(CODE_EXPIRED)
        if challenge.attempts >= settings.sign_in_code_max_attempts:
            raise ProblemError(ATTEMPTS_EXCEEDED)
        challenge.attempts += 1
        return challenge.id, challenge.code_hash


async def issue_tokens(
    session: DbSession,
    device: Session,
    user: User,
    settings: Settings,
    *,
    now: datetime,
) -> Tokens:
    await session.execute(
        insert(SignInActivity)
        .values(user_id=user.id, occurred_at=now)
        .on_conflict_do_nothing()
    )
    refresh = secrets.token_urlsafe(48)
    session.add(
        RefreshToken(
            session_id=device.id,
            token_hash=token_hash(refresh),
            created_at=now,
            expires_at=now + settings.refresh_token_ttl,
        )
    )
    access = jwt.encode(
        {
            "sub": str(user.id),
            "sid": str(device.id),
            "exp": now + settings.access_token_ttl,
        },
        secret(settings),
        algorithm="HS256",
    )
    block = await active_block(session, user.id)
    return Tokens(
        access_token=access,
        refresh_token=refresh,
        expires_in=int(settings.access_token_ttl.total_seconds()),
        user=await user_output(session, user, settings),
        account_block=AccountBlockInfo.model_validate(block) if block else None,
    )


@router.post(
    "/sign-in",
    dependencies=[Depends(require_json_sign_in), Depends(check_token_replay)],
    responses={
        403: {
            "model": Problem,
            "description": "Browser clients must use cookie sign-in.",
        },
        409: {"model": Problem, "description": "Address already claimed."},
    },
)
async def sign_in(data: SignInInput, request: Request, session: DbSession) -> Tokens:
    return await sign_in_device(data, request, session)


async def sign_in_device(
    data: SignInInput,
    request: Request,
    session: DbSession,
    *,
    telegram_launch: TelegramLaunch | None = None,
) -> Tokens:
    settings: Settings = request.app.state.settings
    await rate_limit(request)
    domain = await session.scalar(
        select(EmailDomain).where(
            EmailDomain.domain == data.email.rpartition("@")[2], EmailDomain.active
        )
    )
    if settings.affiliation_list_secret is not None:
        await lock_official_lists(session)
    user = await lock_sign_in_account(session, data.email)
    challenge_id, expected = await count_attempt(
        request, data.email, user_id=user.id if user is not None else None
    )
    if not hmac.compare_digest(
        expected, digest(settings, data.email + ":" + data.code)
    ):
        raise ProblemError(CODE_INVALID)
    # The row lock serializes consumption, registration and device replacement.
    challenge = await session.scalar(
        select(SignInCode).where(SignInCode.id == challenge_id).with_for_update()
    )
    if (
        challenge is None
        or challenge.code_hash != expected
        or challenge.consumed_at
        or challenge.expires_at <= clock.now()
    ):
        raise ProblemError(CODE_EXPIRED)
    registering = user is None
    if user is None:
        if domain is None:
            raise ProblemError(CODE_EXPIRED)
        if data.first_name is None or data.last_name is None:
            raise ProblemError(REGISTRATION_REQUIRED)
        await require_registration_consents(
            session, data.accepted_document_ids, data.cross_border_document_id
        )
        guard = await find_registration_guard(session, data.email, settings)
        if guard is not None and guard.user_id is not None:
            raise ProblemError(EMAIL_CONFLICT)
        try:
            async with session.begin_nested():
                user = User(
                    email=data.email,
                    first_name=data.first_name,
                    last_name=data.last_name,
                    account_type=domain.account_type.value,
                )
                session.add(user)
                await session.flush()
                session.add(
                    UserEmail(
                        user_id=user.id,
                        email=data.email,
                        kind="corporate",
                        verified_at=clock.now(),
                    )
                )
                await session.flush()
        except IntegrityError:
            raise ProblemError(EMAIL_CONFLICT) from None
        await open_account(session, user.id, settings)
        # Subsequent sign-in codes for this address replace this challenge.
        challenge.user_id = user.id
        await confirm_from_address(session, user, data.email, settings)
        await claim_registration_guard(session, guard, user.id)
    await _record_sign_in_status(session, user, data.email, domain)
    challenge.consumed_at = clock.now()
    if telegram_launch is not None:
        await link_telegram(session, user.id, telegram_launch)
    device = await start_device_session(
        request, session, user, data.device_id, device_name=data.device_name
    )
    if registering:
        for document in await current_documents(session):
            if (
                document.id in data.accepted_document_ids
                or document.id == data.cross_border_document_id
            ):
                await record_decision(
                    session, Principal(user.id, device.id), document, accepted=True
                )
    return await issue_tokens(session, device, user, settings, now=clock.now())


async def start_device_session(
    request: Request,
    session: DbSession,
    user: User,
    device_id: UUID,
    *,
    device_name: str | None = None,
) -> Session:
    """Replace a device session while holding the user's account lock."""
    user.last_sign_in_at = clock.now()
    if user.deletion_due_at is None:
        user.deletion_retry_at = None
    old_devices = (
        await session.scalars(
            select(Session)
            .where(
                Session.user_id == user.id,
                Session.device_id == device_id,
                Session.revoked_at.is_(None),
            )
            .with_for_update()
        )
    ).all()
    await revoke_sessions(request, session, old_devices)
    device = Session(
        user_id=user.id,
        device_id=device_id,
        device_name=device_name,
        platform=request.headers["X-Client-Platform"],
    )
    session.add(device)
    await session.flush()
    return device


async def require_non_web_refresh(request: Request) -> None:
    if request.headers["X-Client-Platform"] == ClientPlatform.WEB:
        raise ProblemError(FORBIDDEN)


@router.post(
    "/token/refresh",
    dependencies=[Depends(require_non_web_refresh), Depends(check_token_replay)],
    responses={
        403: {
            "model": Problem,
            "description": "The web client must use cookie refresh. "
            "account_blocked: the current block revoked this session. "
            "An unused, unexpired refresh token and its device ID confirm ownership. "
            "detail is the reason and available_at is the end (omitted if indefinite). "
            "This response issues no credentials.",
        },
    },
)
async def refresh_tokens(
    data: RefreshInput, request: Request, session: DbSession
) -> Tokens:
    return await rotate_tokens(data, request, session)


async def find_refresh_token(session: DbSession, value: str) -> RefreshToken | None:
    return await session.scalar(
        select(RefreshToken).where(RefreshToken.token_hash == token_hash(value))
    )


async def rotate_tokens(
    data: RefreshInput,
    request: Request,
    session: DbSession,
    *,
    cookie_platform: ClientPlatform | None = None,
    expected_user_id: UUID | None = None,
) -> Tokens:
    token = await find_refresh_token(session, data.refresh_token)
    if token is None:
        raise ProblemError(REFRESH_INVALID)
    # Lock the session before reloading the token: all descendants share
    # this lock, including concurrent refresh, sign-out and device sign-in.
    device = await session.scalar(
        select(Session).where(Session.id == token.session_id).with_for_update()
    )
    if device is None or (
        expected_user_id is not None and device.user_id != expected_user_id
    ):
        raise ProblemError(REFRESH_INVALID)
    session_transport = device.platform if device.platform in COOKIE_PLATFORMS else None
    if cookie_platform != session_transport:
        raise ProblemError(REFRESH_INVALID)
    # Multiple tabs share the cookie. A stale tab must not revoke the newer
    # browser session when its own device ID differs from the cookie's session.
    if cookie_platform is not None and device.device_id != data.device_id:
        raise ProblemError(REFRESH_INVALID)
    await session.refresh(token)
    # A web panel session also ends by its short lifetime and idle limit.
    invalid = (
        token.used_at is not None
        or token.expires_at <= clock.now()
        or device.device_id != data.device_id
        or (
            device.platform == ClientPlatform.ADMIN
            and panel_session_expired(device, request.app.state.settings, clock.now())
        )
    )
    if device.revoked_at is not None:
        if not invalid and device.revoked_by_block_id is not None:
            block = await active_block(session, device.user_id)
            if block is not None and block.id == device.revoked_by_block_id:
                raise ProblemError(
                    ACCOUNT_BLOCKED,
                    reason=block.reason,
                    available_at=block.ends_at,
                    headers={"Cache-Control": "no-store"},
                )
        raise ProblemError(REFRESH_INVALID)
    if invalid:
        session_id = device.id
        # Release the row lock and the failed idempotency claim first.
        # Revocation must survive the error response's transaction rollback.
        await session.rollback()
        async with (
            request.app.state.session_factory() as revocations,
            revocations.begin(),
        ):
            revoked = await revocations.scalar(
                select(Session).where(Session.id == session_id).with_for_update()
            )
            if revoked is not None:
                await revoke_sessions(request, revocations, [revoked])
        raise ProblemError(REFRESH_INVALID)
    now = clock.now()
    token.used_at = now
    device.updated_at = now
    user = await session.get(User, device.user_id)
    assert user is not None  # noqa: S101 - foreign key
    # Rotation and the idempotent response commit in one transaction.
    return await issue_tokens(
        session, device, user, request.app.state.settings, now=now
    )


def set_refresh_cookie(
    response: Response,
    value: str,
    max_age: int,
    *,
    platform: ClientPlatform,
) -> None:
    name, path = (
        (PANEL_COOKIE, PANEL_COOKIE_PATH)
        if platform == ClientPlatform.ADMIN
        else (WEB_COOKIE, WEB_COOKIE_PATH)
    )
    response.set_cookie(
        name,
        value,
        max_age=max_age,
        path=path,
        secure=True,
        httponly=True,
        samesite="strict",
    )
    response.headers["Cache-Control"] = "no-store"


async def panel_token_output(
    request: Request, response: Response, session: DbSession, tokens: Tokens
) -> PanelTokens:
    settings: Settings = request.app.state.settings
    token = await find_refresh_token(session, tokens.refresh_token)
    assert token is not None  # noqa: S101 - issued in this transaction
    device = await session.get(Session, token.session_id)
    assert device is not None  # noqa: S101 - foreign key
    deadline = min(device.created_at + settings.panel_session_ttl, token.expires_at)
    set_refresh_cookie(
        response,
        tokens.refresh_token,
        max(0, int((deadline - clock.now()).total_seconds())),
        platform=ClientPlatform.ADMIN,
    )
    return PanelTokens.model_validate(tokens.model_dump())


async def check_panel_replay(
    request: Request, session: DbSession, refresh_cookie: PanelCookie = None
) -> None:
    await check_cookie_replay(request, session, refresh_cookie, ClientPlatform.ADMIN)


async def check_web_replay(
    request: Request, session: DbSession, refresh_cookie: WebCookie = None
) -> None:
    await check_cookie_replay(request, session, refresh_cookie, ClientPlatform.WEB)


async def check_cookie_replay(
    request: Request,
    session: DbSession,
    refresh_cookie: str | None,
    platform: ClientPlatform,
) -> None:
    replay = replayed_response()
    if replay is None:
        return
    panel = platform == ClientPlatform.ADMIN
    name = PANEL_COOKIE if panel else WEB_COOKIE
    cookie = SimpleCookie(replay.headers["Set-Cookie"])[name]
    issued = await find_refresh_token(session, cookie.value)
    if issued is None:
        raise ProblemError(REFRESH_INVALID)
    device = await session.scalar(
        select(Session).where(Session.id == issued.session_id).with_for_update()
    )
    await session.refresh(issued)
    now = clock.now()
    settings: Settings = request.app.state.settings
    if (
        device is None
        or device.platform != platform
        or device.revoked_at is not None
        or issued.used_at is not None
        or issued.expires_at <= now
        or (panel and panel_session_expired(device, settings, now))
    ):
        raise ProblemError(REFRESH_INVALID)
    if request.url.path.endswith("/refresh"):
        # The browser may already have applied the response cookie before
        # the network error. Accept it or the token used by this rotation.
        previous = await find_refresh_token(session, refresh_cookie or "")
        if previous is None or (
            previous.id != issued.id
            and (
                previous.session_id != issued.session_id
                or previous.used_at != issued.created_at
            )
        ):
            raise ProblemError(REFRESH_INVALID)
    del replay.headers["Set-Cookie"]
    deadline = issued.expires_at
    if panel:
        deadline = min(device.created_at + settings.panel_session_ttl, deadline)
    else:
        await update_replayed_block(
            session, replay, json.loads(bytes(replay.body)), device.user_id
        )
    set_refresh_cookie(
        replay,
        cookie.value,
        max(0, int((deadline - now).total_seconds())),
        platform=platform,
    )


@router.post(
    "/panel/sign-in",
    dependencies=[Depends(require_panel_origin), Depends(check_panel_replay)],
    responses={
        200: {"headers": COOKIE_HEADERS},
        403: PANEL_FORBIDDEN_RESPONSE,
        409: {"model": Problem, "description": "Address already claimed."},
    },
)
async def panel_sign_in(
    data: SignInInput, request: Request, response: Response, session: DbSession
) -> PanelTokens:
    """Start a device-bound panel session and put its refresh token in a cookie."""
    tokens = await sign_in_device(data, request, session)
    return await panel_token_output(request, response, session, tokens)


@router.post(
    "/panel/refresh",
    dependencies=[Depends(require_panel_origin), Depends(check_panel_replay)],
    responses={
        200: {"headers": COOKIE_HEADERS},
        403: {
            "model": Problem,
            "description": "The panel Origin or platform is forbidden, or the account "
            "was blocked and its session revoked (account_blocked).",
        },
    },
)
async def panel_refresh(
    data: PanelDeviceInput,
    request: Request,
    response: Response,
    session: DbSession,
    refresh_cookie: PanelCookie = None,
) -> PanelTokens:
    """Rotate the refresh cookie and issue a new access token for the same device."""
    if not refresh_cookie or len(refresh_cookie) > REFRESH_TOKEN_MAX_LENGTH:
        raise ProblemError(REFRESH_INVALID)
    tokens = await rotate_tokens(
        RefreshInput(refresh_token=refresh_cookie, device_id=data.device_id),
        request,
        session,
        cookie_platform=ClientPlatform.ADMIN,
    )
    return await panel_token_output(request, response, session, tokens)


async def panel_logout_device(
    data: PanelDeviceInput, session: DbSession, refresh_cookie: PanelCookie = None
) -> Session | None:
    return await cookie_logout_device(
        data, session, refresh_cookie, ClientPlatform.ADMIN
    )


async def web_logout_device(
    data: WebDeviceInput, session: DbSession, refresh_cookie: WebCookie = None
) -> Session | None:
    device = await cookie_logout_device(
        data, session, refresh_cookie, ClientPlatform.WEB
    )
    replay = replayed_response()
    if (
        replay is not None
        and "Set-Cookie" in replay.headers
        and device is not None
        and device.revoked_at is None
    ):
        # A retry from another tab must not clear a newly established session.
        del replay.headers["Set-Cookie"]
    return device


async def cookie_logout_device(
    data: PanelDeviceInput,
    session: DbSession,
    refresh_cookie: str | None,
    platform: ClientPlatform,
) -> Session | None:
    device = None
    if refresh_cookie and len(refresh_cookie) <= REFRESH_TOKEN_MAX_LENGTH:
        device = await session.scalar(
            select(Session)
            .join(RefreshToken, RefreshToken.session_id == Session.id)
            .where(
                RefreshToken.token_hash == token_hash(refresh_cookie),
                Session.platform == platform,
                Session.device_id == data.device_id,
            )
            .with_for_update(of=Session)
        )
    replay = replayed_response()
    if device is None and replay is not None and "Set-Cookie" in replay.headers:
        del replay.headers["Set-Cookie"]
    return device


@router.post(
    "/panel/sign-out",
    status_code=204,
    dependencies=[Depends(require_panel_origin)],
    responses={204: {"headers": COOKIE_HEADERS}, 403: PANEL_FORBIDDEN_RESPONSE},
)
async def panel_sign_out(
    request: Request,
    session: DbSession,
    data: PanelDeviceInput,
    cookie_device: Annotated[Session | None, Depends(panel_logout_device)],
) -> Response:
    """Revoke the panel session and clear its refresh cookie.

    An access token can sign out an older tab after another sign-in replaces
    its cookie.
    """
    response = Response(status_code=204)
    if cookie_device is not None:
        await revoke_sessions(request, session, [cookie_device])
        set_refresh_cookie(response, "", 0, platform=ClientPlatform.ADMIN)
    elif (principal := request.state.principal) is not None:
        # An older tab can still sign out with its own access token when
        # another tab has replaced the shared refresh cookie.
        device = await session.scalar(
            select(Session)
            .where(
                Session.id == principal.session_id,
                Session.platform == ClientPlatform.ADMIN,
                Session.device_id == data.device_id,
            )
            .with_for_update()
        )
        if device is not None:
            await revoke_sessions(request, session, [device])
    return response


async def web_token_output(
    response: Response, session: DbSession, tokens: Tokens
) -> WebTokens:
    token = await find_refresh_token(session, tokens.refresh_token)
    assert token is not None  # noqa: S101 - issued in this transaction
    set_refresh_cookie(
        response,
        tokens.refresh_token,
        max(0, int((token.expires_at - clock.now()).total_seconds())),
        platform=ClientPlatform.WEB,
    )
    return WebTokens.model_validate(tokens.model_dump())


@router.post(
    "/web/sign-in",
    dependencies=[Depends(require_web_origin), Depends(check_web_replay)],
    responses={
        200: {"headers": COOKIE_HEADERS},
        403: WEB_FORBIDDEN_RESPONSE,
        409: {
            "model": Problem,
            "description": "Address or Telegram link already claimed.",
        },
        503: {"model": Problem, "description": "Telegram sign-in is disabled."},
    },
)
async def web_sign_in(
    data: WebSignInInput, request: Request, response: Response, session: DbSession
) -> WebTokens:
    """Start a student web session by e-mail, optionally linking Telegram."""
    launch = (
        validate_telegram_launch(data.telegram_init_data, request.app.state.settings)
        if data.telegram_init_data is not None
        else None
    )
    tokens = await sign_in_device(data, request, session, telegram_launch=launch)
    return await web_token_output(response, session, tokens)


async def reject_telegram_sign_in_replay() -> None:
    if replayed_response() is not None:
        raise ProblemError(TELEGRAM_REPLAYED)


@router.post(
    "/web/telegram/sign-in",
    dependencies=[Depends(require_web_origin), Depends(reject_telegram_sign_in_replay)],
    responses={
        200: {"headers": COOKIE_HEADERS},
        403: WEB_FORBIDDEN_RESPONSE,
        404: {"model": Problem, "description": "Telegram account is not linked."},
        409: {"model": Problem, "description": "Launch data was already used."},
        503: {"model": Problem, "description": "Telegram sign-in is disabled."},
    },
)
async def telegram_sign_in(
    data: TelegramSignInInput, request: Request, response: Response, session: DbSession
) -> WebTokens:
    """Exchange one signed Telegram launch for a student web session."""
    settings: Settings = request.app.state.settings
    await rate_limit(request)
    launch = validate_telegram_launch(data.init_data, settings)
    user = await lock_linked_telegram_user(session, launch)
    await consume_telegram_launch(session, launch)
    device = await start_device_session(request, session, user, data.device_id)
    tokens = await issue_tokens(session, device, user, settings, now=clock.now())
    return await web_token_output(response, session, tokens)


@router.post(
    "/web/refresh",
    dependencies=[Depends(require_web_origin), Depends(check_web_replay)],
    responses={
        200: {"headers": COOKIE_HEADERS},
        404: {"model": Problem, "description": "Telegram account is not linked."},
        503: {"model": Problem, "description": "Telegram sign-in is disabled."},
        403: {
            "model": Problem,
            "description": "The web Origin or platform is forbidden, or the account "
            "was blocked and its session revoked (account_blocked).",
        },
    },
)
async def web_refresh(
    data: WebRefreshInput,
    request: Request,
    response: Response,
    session: DbSession,
    refresh_cookie: WebCookie = None,
) -> WebTokens:
    """Rotate the refresh cookie and issue a new access token for this device."""
    if not refresh_cookie or len(refresh_cookie) > REFRESH_TOKEN_MAX_LENGTH:
        raise ProblemError(REFRESH_INVALID)
    expected_user_id = None
    if data.telegram_init_data is not None:
        launch = validate_telegram_launch(
            data.telegram_init_data, request.app.state.settings
        )
        expected_user_id = (await lock_linked_telegram_user(session, launch)).id
    tokens = await rotate_tokens(
        RefreshInput(refresh_token=refresh_cookie, device_id=data.device_id),
        request,
        session,
        cookie_platform=ClientPlatform.WEB,
        expected_user_id=expected_user_id,
    )
    return await web_token_output(response, session, tokens)


@router.post(
    "/web/sign-out",
    status_code=204,
    dependencies=[Depends(require_web_origin)],
    responses={204: {"headers": COOKIE_HEADERS}, 403: WEB_FORBIDDEN_RESPONSE},
)
async def web_sign_out(
    request: Request,
    session: DbSession,
    cookie_device: Annotated[Session | None, Depends(web_logout_device)],
) -> Response:
    """Revoke the student web session and clear its refresh cookie."""
    response = Response(status_code=204, headers={"Cache-Control": "no-store"})
    if cookie_device is not None:
        await revoke_sessions(request, session, [cookie_device])
        set_refresh_cookie(response, "", 0, platform=ClientPlatform.WEB)
    return response


@router.post("/sign-out", status_code=204)
async def sign_out(
    request: Request, session: DbSession, principal: CurrentUser
) -> Response:
    device = await session.scalar(
        select(Session).where(Session.id == principal.session_id).with_for_update()
    )
    if device is not None:
        await revoke_sessions(request, session, [device])
    return Response(status_code=204)
