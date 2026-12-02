"""Device-signed in-person checks and administrative proof for area claims."""

from datetime import timedelta
from enum import StrEnum
from typing import Annotated, Any, Literal
from uuid import UUID, uuid4

from fastapi import Depends, Request, Response
from pydantic import BaseModel, ConfigDict, Field, StringConstraints
from sqlalchemy import or_, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Mapped, mapped_column

from campus.core import clock
from campus.core.audit import REASON_MAX_LENGTH
from campus.core.config import Settings
from campus.core.db import Base
from campus.core.i18n import N_
from campus.core.web import (
    CurrentUser,
    DbSession,
    Instant,
    Page,
    PageQuery,
    Problem,
    ProblemError,
    ProblemType,
    api_router,
    paginate,
    request_locale,
    sort_by,
)
from campus.core.web.problems import NOT_FOUND
from campus.modules.files import ProfilePhoto, profile_photo
from campus.modules.identity import (
    AFFILIATION_CHANGED,
    FORBIDDEN,
    Affiliation,
    AffiliationState,
    AreaKind,
    ConfirmationChannel,
    PermissionContext,
    Permissions,
    Role,
    RoleAssignment,
    User,
    confirm_affiliation,
    confirmed_areas,
    current_affiliation,
    lock_affiliation_user,
    require_confirmable,
    require_roles,
    revoke_affiliation,
    user_affiliations,
    user_roles,
)
from campus.modules.reputation import (
    QR_KEY_INVALID,
    QR_NONCE_REUSED,
    DeviceKey,
    SignedOnlinePayload,
    active_signing_key,
    base64url_encode,
    check_online_time,
    decode_signed_payload,
    verify_signature,
)
from campus.modules.university import AccountType, Dormitory, Faculty

HEADMAN_AVAILABLE = ProblemType(
    "affiliation_headman_available",
    409,
    N_("A headman is available to confirm this area affiliation."),
)

router = api_router(prefix="/affiliations", tags=["Affiliations"])
admin_router = api_router(
    prefix="/users/{user_id}/affiliations",
    tags=["administration"],
    dependencies=[Depends(require_roles(Role.ADMINISTRATOR))],
)
PROOF_RESPONSES: dict[int | str, dict[str, Any]] = {
    403: {"model": Problem, "description": "Permission denied or invalid device key."},
    404: {"model": Problem, "description": "User or claim not found."},
    409: {"model": Problem, "description": "Claim or proof conflict."},
}


class UsedAffiliationNonce(Base):
    """A nonce is consumed only when the confirmation is committed."""

    __tablename__ = "profile_used_affiliation_nonce"

    nonce: Mapped[UUID] = mapped_column(primary_key=True)


class AffiliationCodePayload(SignedOnlinePayload):
    version: Literal[1] = Field(alias="v")
    purpose: Literal["affiliation"]
    claim_id: UUID
    kind: AreaKind
    area_id: UUID


class AffiliationCode(BaseModel):
    payload: str = Field(
        description=(
            "Base64url UTF-8 JSON with v, purpose, presenter_id, key_id, issued_at, "
            "nonce, claim_id, kind and area_id. Sign the decoded bytes with the "
            "current device's Ed25519 key."
        )
    )
    expires_at: Instant


class AffiliationScanInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    payload: str = Field(max_length=4096, description="The issued base64url payload.")
    signature: str = Field(
        max_length=256,
        description="Base64url Ed25519 signature of the decoded payload.",
    )


class AffiliationSummary(BaseModel):
    claim_id: UUID
    kind: AreaKind
    area_id: UUID
    state: AffiliationState


class AffiliationCard(AffiliationSummary):
    user_id: UUID
    first_name: str
    last_name: str
    photo: ProfilePhoto | None


class AffiliationMember(BaseModel):
    id: UUID
    first_name: str
    last_name: str


class AffiliationDocument(StrEnum):
    STUDENT_ID = "student_id"
    CAMPUS_PASS = "pass"  # noqa: S105 - document type


class AffiliationDocumentInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    document_type: AffiliationDocument


DecisionReason = Annotated[
    str,
    StringConstraints(
        strip_whitespace=True, min_length=1, max_length=REASON_MAX_LENGTH
    ),
]


class AffiliationRevokeInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    reason: DecisionReason


class AffiliationRevocation(AffiliationSummary):
    decision_id: UUID


class AdminAffiliationDetails(AffiliationSummary):
    area_name: str
    channel: ConfirmationChannel | None
    expires_at: Instant | None
    can_confirm: bool
    can_revoke: bool


class AdminAffiliationCard(BaseModel):
    first_name: str
    last_name: str
    affiliations: list[AdminAffiliationDetails]


def _summary(row: Affiliation) -> AffiliationSummary:
    return AffiliationSummary(
        claim_id=row.id,
        kind=AreaKind(row.kind),
        area_id=row.area_id,
        state=row.effective_state(),
    )


async def _lock_people(
    session: DbSession, actor_id: UUID, user_id: UUID
) -> tuple[User, User]:
    # Profile changes, role changes and device recovery use the same user locks.
    people = {
        user.id: user
        for user in await session.scalars(
            select(User)
            .where(User.id.in_((actor_id, user_id)))
            .order_by(User.id)
            .with_for_update()
            .execution_options(populate_existing=True)
        )
    }
    if user_id not in people:
        raise ProblemError(NOT_FOUND)
    if actor_id not in people:
        raise ProblemError(FORBIDDEN)
    return people[actor_id], people[user_id]


async def _headman_scope(session: DbSession, actor: User, row: Affiliation) -> None:
    context = PermissionContext(
        actor.id, actor.account_type, await user_roles(session, actor.id)
    )
    context.require_scope(dormitory_id=row.dormitory_id, faculty_id=row.faculty_id)
    if actor.id == row.user_id or actor.account_type != AccountType.STUDENT:
        raise ProblemError(FORBIDDEN)
    if (await confirmed_areas(session, actor)).get(AreaKind(row.kind)) != row.area_id:
        raise ProblemError(FORBIDDEN)


async def _admin_claim(
    session: DbSession, permissions: Permissions, user_id: UUID, claim_id: UUID
) -> tuple[User, Affiliation]:
    # The panel dependency already locks the actor's session. Lock only the
    # target's profile, so a concurrent logout can still lock the actor user.
    if permissions.user_id == user_id:
        raise ProblemError(FORBIDDEN)
    user = await lock_affiliation_user(session, user_id)
    return user, await current_affiliation(session, user, claim_id)


async def _require_no_headman(session: DbSession, row: Affiliation) -> None:
    scope = getattr(RoleAssignment, f"{row.kind}_id")
    member_scope = getattr(Affiliation, f"{row.kind}_id")
    profile_scope = getattr(User, f"{row.kind}_id")
    has_headman = await session.scalar(
        select(
            select(RoleAssignment.id)
            .join(User, User.id == RoleAssignment.user_id)
            .join(Affiliation, Affiliation.user_id == User.id)
            .where(
                RoleAssignment.role == Role.HEADMAN,
                scope == row.area_id,
                User.account_type == AccountType.STUDENT,
                profile_scope == row.area_id,
                member_scope == row.area_id,
                Affiliation.state == AffiliationState.CONFIRMED,
                or_(
                    Affiliation.expires_at.is_(None),
                    Affiliation.expires_at > clock.now(),
                ),
            )
            .exists()
        )
    )
    if has_headman:
        raise ProblemError(HEADMAN_AVAILABLE)


@router.get("/me/{kind}/code", responses=PROOF_RESPONSES)
async def get_affiliation_code(
    kind: AreaKind,
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
) -> AffiliationCode:
    """Get fresh server-time claims to sign and display as a personal QR code."""
    settings: Settings = request.app.state.settings
    user = await lock_affiliation_user(session, principal.user_id)
    row = await session.scalar(
        select(Affiliation).where(
            Affiliation.user_id == user.id, Affiliation.kind == kind
        )
    )
    if row is None:
        raise ProblemError(NOT_FOUND)
    await current_affiliation(session, user, row.id)
    await require_confirmable(session, user, row, settings)
    key_id = await session.scalar(
        select(DeviceKey.id).where(
            DeviceKey.session_id == principal.session_id,
            DeviceKey.user_id == user.id,
            DeviceKey.revoked_at.is_(None),
        )
    )
    if key_id is None:
        raise ProblemError(QR_KEY_INVALID)

    now = clock.now()
    payload = AffiliationCodePayload(
        v=1,
        purpose="affiliation",
        presenter_id=user.id,
        key_id=key_id,
        issued_at=now,
        nonce=uuid4(),
        claim_id=row.id,
        kind=kind,
        area_id=row.area_id,
    )
    response.headers["Cache-Control"] = "private, no-store"
    return AffiliationCode(
        payload=base64url_encode(payload.model_dump_json(by_alias=True).encode()),
        expires_at=now + settings.affiliation_code_ttl,
    )


async def _verified_code(
    session: DbSession,
    settings: Settings,
    permissions: Permissions,
    data: AffiliationScanInput,
) -> tuple[User, Affiliation, UUID]:
    permissions.require_role(Role.HEADMAN)
    raw, payload = decode_signed_payload(data.payload, AffiliationCodePayload)
    actor, user = await _lock_people(session, permissions.user_id, payload.presenter_id)
    key = await active_signing_key(session, payload)
    verify_signature(key, raw, data.signature)
    check_online_time(
        payload, ttl=settings.affiliation_code_ttl, clock_skew=timedelta(0)
    )
    row = await current_affiliation(session, user, payload.claim_id)
    if row.kind != payload.kind or row.area_id != payload.area_id:
        raise ProblemError(AFFILIATION_CHANGED)
    await _headman_scope(session, actor, row)
    if await session.get(UsedAffiliationNonce, payload.nonce) is not None:
        raise ProblemError(QR_NONCE_REUSED)
    await require_confirmable(session, user, row, settings)
    return user, row, payload.nonce


async def _preview_claim(
    data: AffiliationScanInput,
    request: Request,
    session: DbSession,
    permissions: Permissions,
) -> tuple[User, Affiliation]:
    user, row, _ = await _verified_code(
        session, request.app.state.settings, permissions, data
    )
    return user, row


@router.post("/scan", responses=PROOF_RESPONSES)
async def scan_affiliation_code(
    claim: Annotated[tuple[User, Affiliation], Depends(_preview_claim)],
    request: Request,
    response: Response,
    session: DbSession,
) -> AffiliationCard:
    """Preview the signed claim and its holder before a headman confirms it."""
    settings: Settings = request.app.state.settings
    user, row = claim
    response.headers["Cache-Control"] = "private, no-store"
    return AffiliationCard(
        **_summary(row).model_dump(),
        user_id=user.id,
        first_name=user.first_name,
        last_name=user.last_name,
        photo=await profile_photo(session, settings, user.id),
    )


@router.post(
    "/confirm",
    responses=PROOF_RESPONSES,
    dependencies=[Depends(require_roles(Role.HEADMAN))],
)
async def confirm_affiliation_code(
    data: AffiliationScanInput,
    request: Request,
    session: DbSession,
    permissions: Permissions,
) -> AffiliationSummary:
    """Recheck the signed code and consume its nonce atomically with the proof."""
    settings: Settings = request.app.state.settings
    user, row, nonce = await _verified_code(session, settings, permissions, data)
    inserted = await session.scalar(
        insert(UsedAffiliationNonce)
        .values(nonce=nonce)
        .on_conflict_do_nothing()
        .returning(UsedAffiliationNonce.nonce)
    )
    if inserted is None:
        raise ProblemError(QR_NONCE_REUSED)
    return _summary(
        await confirm_affiliation(
            session,
            user_id=user.id,
            claim_id=row.id,
            channel=ConfirmationChannel.HEADMAN,
            actor_id=permissions.user_id,
            settings=settings,
        )
    )


@router.get(
    "/{kind}/{area_id}/members",
    responses={
        400: {"model": Problem, "description": "Invalid page cursor."},
        403: {"model": Problem, "description": "No active headman scope here."},
    },
    dependencies=[Depends(require_roles(Role.HEADMAN))],
)
async def list_affiliation_members(  # noqa: PLR0913, PLR0917 - request parts
    kind: AreaKind,
    area_id: UUID,
    request: Request,
    response: Response,
    session: DbSession,
    permissions: Permissions,
    page: PageQuery,
) -> Page[AffiliationMember]:
    """List current confirmed members of a headman's own dormitory or faculty."""
    actor = await lock_affiliation_user(session, permissions.user_id)
    context = PermissionContext(
        actor.id, actor.account_type, await user_roles(session, actor.id)
    )
    dormitory = kind == AreaKind.DORMITORY
    context.require_scope(
        dormitory_id=area_id if dormitory else None,
        faculty_id=None if dormitory else area_id,
    )
    if (
        actor.account_type != AccountType.STUDENT
        or (await confirmed_areas(session, actor)).get(kind) != area_id
    ):
        raise ProblemError(FORBIDDEN)

    claim_area = Affiliation.dormitory_id if dormitory else Affiliation.faculty_id
    profile_area = User.dormitory_id if dormitory else User.faculty_id
    query = (
        select(User)
        .join(Affiliation, Affiliation.user_id == User.id)
        .where(
            Affiliation.kind == kind,
            claim_area == area_id,
            profile_area == area_id,
            Affiliation.state == AffiliationState.CONFIRMED,
            or_(Affiliation.expires_at.is_(None), Affiliation.expires_at > clock.now()),
        )
    )
    query = sort_by(query, "last_name", {"last_name": User.last_name}, User.id)
    response.headers["Cache-Control"] = "private, no-store"
    return await paginate(
        session,
        query,
        page,
        AffiliationMember,
        settings=request.app.state.settings,
        context=f"affiliation-members:{actor.id}:{kind}:{area_id}",
    )


@router.get("/users/{user_id}", responses={403: {"model": Problem}})
async def headman_user_affiliations(
    user_id: UUID, session: DbSession, permissions: Permissions
) -> list[AffiliationSummary]:
    """List another user's confirmed claims in the headman's confirmed scopes."""
    permissions.require_role(Role.HEADMAN)
    actor = await session.get(User, permissions.user_id)
    if (
        actor is None
        or actor.account_type != AccountType.STUDENT
        or actor.id == user_id
    ):
        raise ProblemError(FORBIDDEN)
    areas = await confirmed_areas(session, actor)
    scopes = {
        assignment.dormitory_id or assignment.faculty_id
        for assignment in permissions.roles
        if assignment.role == Role.HEADMAN
    }
    return [
        _summary(row)
        for row in await user_affiliations(session, user_id)
        if row.area_id in scopes
        and areas.get(AreaKind(row.kind)) == row.area_id
        and row.effective_state() == AffiliationState.CONFIRMED
    ]


@router.post(
    "/users/{user_id}/{claim_id}/revoke",
    responses=PROOF_RESPONSES,
    dependencies=[Depends(require_roles(Role.HEADMAN))],
)
async def headman_revoke_affiliation(
    user_id: UUID,
    claim_id: UUID,
    data: AffiliationRevokeInput,
    session: DbSession,
    permissions: Permissions,
) -> AffiliationRevocation:
    """Revoke a confirmed claim in the headman's own area."""
    actor, user = await _lock_people(session, permissions.user_id, user_id)
    row = await current_affiliation(session, user, claim_id)
    await _headman_scope(session, actor, row)
    decision = await revoke_affiliation(
        session,
        row,
        actor_id=actor.id,
        channel=ConfirmationChannel.HEADMAN,
        reason=data.reason,
    )
    return AffiliationRevocation(**_summary(row).model_dump(), decision_id=decision.id)


@admin_router.get("/card", responses={404: {"model": Problem}})
async def admin_affiliation_card(
    user_id: UUID,
    request: Request,
    response: Response,
    session: DbSession,
    permissions: Permissions,
) -> AdminAffiliationCard:
    """Read only the identity and proof details needed by the affiliation panel."""
    user = await session.get(User, user_id)
    if user is None:
        raise ProblemError(NOT_FOUND)
    locale = request_locale(request)
    response.headers["Cache-Control"] = "private, no-store"
    response.headers["Content-Language"] = locale
    affiliations = []
    for row in await user_affiliations(session, user_id):
        area = (
            await session.get(Dormitory, row.area_id)
            if row.kind == AreaKind.DORMITORY
            else await session.get(Faculty, row.area_id)
        )
        assert area is not None  # noqa: S101 - constrained by the affiliation FK
        can_confirm = can_revoke = False
        if permissions.user_id != user.id:
            try:
                await current_affiliation(session, user, row.id)
                can_revoke = row.effective_state() == AffiliationState.CONFIRMED
                await require_confirmable(
                    session, user, row, request.app.state.settings
                )
                await _require_no_headman(session, row)
            except ProblemError:
                pass
            else:
                can_confirm = True
        affiliations.append(
            AdminAffiliationDetails(
                **_summary(row).model_dump(),
                area_name=area.name_in(locale),
                channel=ConfirmationChannel(row.channel)
                if row.channel is not None
                else None,
                expires_at=row.expires_at,
                can_confirm=can_confirm,
                can_revoke=can_revoke,
            )
        )
    return AdminAffiliationCard(
        first_name=user.first_name, last_name=user.last_name, affiliations=affiliations
    )


@admin_router.get("", responses={404: {"model": Problem}})
async def admin_user_affiliations(
    user_id: UUID, session: DbSession
) -> list[AffiliationSummary]:
    """List the current claims for a user's panel card."""
    if await session.get(User, user_id) is None:
        raise ProblemError(NOT_FOUND)
    return [_summary(row) for row in await user_affiliations(session, user_id)]


@admin_router.post("/{claim_id}/confirm", responses=PROOF_RESPONSES)
async def admin_confirm_affiliation(  # noqa: PLR0913, PLR0917 - request parts
    user_id: UUID,
    claim_id: UUID,
    data: AffiliationDocumentInput,
    request: Request,
    session: DbSession,
    permissions: Permissions,
) -> AffiliationSummary:
    """Confirm a claim in an area without a headman after checking a document."""
    settings: Settings = request.app.state.settings
    user, row = await _admin_claim(session, permissions, user_id, claim_id)
    await require_confirmable(session, user, row, settings)
    await _require_no_headman(session, row)
    return _summary(
        await confirm_affiliation(
            session,
            user_id=user.id,
            claim_id=row.id,
            channel=ConfirmationChannel.ADMINISTRATOR,
            actor_id=permissions.user_id,
            settings=settings,
            document_type=data.document_type,
        )
    )


@admin_router.post("/{claim_id}/revoke", responses=PROOF_RESPONSES)
async def admin_revoke_affiliation(
    user_id: UUID,
    claim_id: UUID,
    data: AffiliationRevokeInput,
    session: DbSession,
    permissions: Permissions,
) -> AffiliationRevocation:
    """Revoke a confirmed claim from the administrative panel."""
    _, row = await _admin_claim(session, permissions, user_id, claim_id)
    decision = await revoke_affiliation(
        session,
        row,
        actor_id=permissions.user_id,
        channel=ConfirmationChannel.ADMINISTRATOR,
        reason=data.reason,
    )
    return AffiliationRevocation(**_summary(row).model_dump(), decision_id=decision.id)
