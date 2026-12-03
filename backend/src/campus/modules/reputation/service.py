"""Ed25519 device keys and online QR confirmation of an interaction."""

import base64
import binascii
import hashlib
import hmac
import json
import re
import secrets
from dataclasses import dataclass
from datetime import datetime, timedelta
from enum import StrEnum
from typing import Any, Literal
from uuid import UUID

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
from pydantic import BaseModel, ConfigDict, Field, ValidationError
from sqlalchemy import delete, func, or_, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.anonymization import AccountAnonymized, on_account_anonymized
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.web import Instant, ProblemError, ProblemType
from campus.core.web.auth import digest
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import Session
from campus.modules.listings import (
    LOST_AND_FOUND_KIND,
    PURCHASE_PAID,
    CompletionMethod,
    Interaction,
    InteractionStatus,
    Listing,
    LoanStage,
    accepted_at,
    hand_over_loan,
    locked,
    no_showed_at,
    transition,
)
from campus.modules.moderation import Dispute, DisputeAction, DisputeStatus
from campus.modules.reputation.models import (
    ConfirmationCode,
    DeviceKey,
    NoShowMark,
    NoShowStatus,
    QrMode,
    QrScan,
)

# These scenarios complete through a personal meeting. A loan completes
# through the return action, and a purchase through pickup of a paid share.
QR_COMPLETION_KINDS = frozenset(
    {"giveaway", "exchange", "skill", "help", "loan", "purchase", LOST_AND_FOUND_KIND}
)
QR_ALGORITHM = "ed25519"
PUBLIC_KEY_SIZE = 32
SIGNATURE_SIZE = 64
CONFIRMATION_CODE_LENGTH = 6

QR_PAYLOAD_INVALID = ProblemType(
    "qr_payload_invalid",
    422,
    N_("QR code rejected"),
    N_("The QR code payload is malformed or does not match the request."),
)
QR_SIGNATURE_INVALID = ProblemType(
    "qr_signature_invalid",
    422,
    N_("QR code rejected"),
    N_("The QR code signature is invalid."),
)
QR_KEY_INVALID = ProblemType(
    "qr_key_invalid",
    403,
    N_("QR code rejected"),
    N_("The device key is unknown, revoked or belongs to another user."),
)
QR_NOT_PARTICIPANT = ProblemType(
    "qr_not_participant",
    403,
    N_("Forbidden"),
    N_("Only the two participants of the interaction can confirm it."),
)
QR_SAME_PARTICIPANT = ProblemType(
    "qr_same_participant",
    403,
    N_("Forbidden"),
    N_("The same participant cannot show and scan the same QR code."),
)
QR_NOT_ACCEPTED = ProblemType(
    "qr_not_accepted",
    409,
    N_("QR code cannot be used"),
    N_("The interaction is not accepted and cannot be completed."),
)
QR_EXPIRED = ProblemType(
    "qr_expired",
    409,
    N_("QR code expired"),
    N_("The online QR code is older than the allowed lifetime."),
)
QR_NOT_YET_VALID = ProblemType(
    "qr_not_yet_valid",
    409,
    N_("QR code is from the future"),
    N_("The QR code time is ahead of the server clock by too much."),
)
QR_ISSUED_IN_FUTURE = ProblemType(
    "qr_issued_in_future",
    409,
    N_("QR code is from the future"),
    N_("The offline QR code time is later than the server received it."),
)
QR_BEFORE_ACCEPTANCE = ProblemType(
    "qr_before_acceptance",
    409,
    N_("QR code predates acceptance"),
    N_("The offline QR code was formed before the interaction was accepted."),
)
QR_ACCEPTANCE_UNKNOWN = ProblemType(
    "qr_acceptance_unknown",
    409,
    N_("QR acceptance time is unavailable"),
    N_(
        "The server has no trusted acceptance time for this interaction and"
        " cannot verify the offline QR code."
    ),
)
QR_CONFIRMATION_CONFLICT = ProblemType(
    "qr_confirmation_conflict",
    409,
    N_("QR confirmation conflict"),
    N_("This device confirmation ID was already used for a different payload."),
)
QR_NONCE_REUSED = ProblemType(
    "qr_nonce_reused",
    409,
    N_("QR code already used"),
    N_("This one-time QR code has already been used."),
)
QR_ALREADY_COMPLETED = ProblemType(
    "qr_already_completed",
    409,
    N_("Interaction already completed"),
    N_("The interaction was completed by another method."),
)
QR_AFTER_NO_SHOW = ProblemType(
    "qr_after_no_show",
    409,
    N_("QR code formed after the no-show"),
    N_(
        "The interaction was marked 'did not take place' before this QR code"
        " was formed; only a code formed earlier lifts the mark."
    ),
)
QR_ALREADY_CONFIRMED = ProblemType(
    "qr_already_confirmed",
    409,
    N_("Interaction already confirmed"),
    N_(
        "The meeting or stage is already confirmed. The client should treat this"
        " as 'already confirmed' and remove the offline code from its queue."
    ),
)
QR_UNAVAILABLE = ProblemType(
    "qr_unavailable",
    409,
    N_("QR confirmation is unavailable"),
    N_("This type of interaction is not completed with an online QR code."),
)
QR_STAGE_UNAVAILABLE = ProblemType(
    "qr_stage_unavailable",
    409,
    N_("QR code cannot complete this stage"),
    N_(
        "Confirm the current scenario stage by its own action; an online QR"
        " code completes only the final meeting."
    ),
)
QR_LOAN_ACTION_REQUIRED = ProblemType(
    "qr_loan_action_required",
    409,
    N_("Confirm the loan by its own action"),
    N_(
        "A loan is confirmed by its handover or return action; a plain code"
        " does not complete it."
    ),
)
QR_LOAN_ALREADY_ISSUED = ProblemType(
    "qr_loan_already_issued",
    409,
    N_("The item was already handed over"),
    N_("Confirm the return of the item instead of handing it over again."),
)
QR_LOAN_RETURN_MARKED = ProblemType(
    "qr_loan_return_marked",
    409,
    N_("The loan was marked 'not returned'"),
    N_(
        "The owner marked the item as not returned; the returned item is"
        " confirmed through the dispute decision."
    ),
)
DEVICE_KEY_CONFLICT = ProblemType(
    "device_key_conflict",
    409,
    N_("Device key conflict"),
    N_("This public key is already registered to another device session."),
)
CODE_INVALID = ProblemType(
    "confirmation_code_invalid",
    422,
    N_("Confirmation code rejected"),
    N_("The six-digit confirmation code is invalid."),
)
CODE_EXPIRED = ProblemType(
    "confirmation_code_expired",
    409,
    N_("Confirmation code expired"),
    N_("The six-digit confirmation code has expired; request a new one."),
)
CODE_ATTEMPTS_EXCEEDED = ProblemType(
    "confirmation_code_attempts_exceeded",
    429,
    N_("Confirmation code attempts exceeded"),
    N_("This interaction has no confirmation-code attempts left."),
)
CODE_NOT_PARTICIPANT = ProblemType(
    "confirmation_code_not_participant",
    403,
    N_("Forbidden"),
    N_("Only the two participants of the interaction can use its code."),
)
CODE_SAME_PARTICIPANT = ProblemType(
    "confirmation_code_same_participant",
    403,
    N_("Forbidden"),
    N_("The same participant cannot issue and enter the same code."),
)
CODE_NOT_ACCEPTED = ProblemType(
    "confirmation_code_not_accepted",
    409,
    N_("Confirmation code cannot be used"),
    N_("The interaction is not accepted and cannot be completed."),
)
CODE_ALREADY_COMPLETED = ProblemType(
    "confirmation_code_already_completed",
    409,
    N_("Interaction already completed"),
    N_("The interaction was completed by another method."),
)
CODE_UNAVAILABLE = ProblemType(
    "confirmation_code_unavailable",
    409,
    N_("Confirmation code is unavailable"),
    N_("This type of interaction is not completed with a confirmation code."),
)
CODE_STAGE_UNAVAILABLE = ProblemType(
    "confirmation_code_stage_unavailable",
    409,
    N_("Confirmation code cannot complete this stage"),
    N_(
        "Confirm the current scenario stage by its own action; a confirmation"
        " code completes only the final meeting."
    ),
)

# These problems are part of the code-confirmation attempt and are safe to
# commit together with the idempotency key: none of them is raised after the
# interaction or the journal has been modified.
CODE_CONFIRM_PROBLEMS = frozenset(
    {
        CODE_INVALID,
        CODE_EXPIRED,
        CODE_ATTEMPTS_EXCEEDED,
        CODE_NOT_PARTICIPANT,
        CODE_SAME_PARTICIPANT,
        CODE_NOT_ACCEPTED,
        CODE_ALREADY_COMPLETED,
        CODE_UNAVAILABLE,
        CODE_STAGE_UNAVAILABLE,
    }
)

_BASE64URL = re.compile(r"[A-Za-z0-9_-]+={0,2}")


async def _lift_no_show(
    session: AsyncSession, interaction_id: UUID, now: datetime
) -> list[UUID]:
    """Remove every no-show mark of an interaction a valid QR just completed.

    The dispute of mutual allegations becomes moot: the meeting did happen.
    Marks stay as rows so the chronology and the audit trail keep the fact.
    """
    removed = list(
        (
            await session.execute(
                update(NoShowMark)
                .where(
                    NoShowMark.interaction_id == interaction_id,
                    NoShowMark.status != NoShowStatus.REMOVED,
                )
                .values(
                    status=NoShowStatus.REMOVED.value,
                    removed_at=now,
                    updated_at=now,
                )
                .returning(NoShowMark.id)
            )
        ).scalars()
    )
    await session.execute(
        update(Dispute)
        .where(
            Dispute.interaction_id == interaction_id,
            Dispute.status == DisputeStatus.OPEN.value,
        )
        .values(
            status=DisputeStatus.RESOLVED.value,
            resolved_at=now,
            action=DisputeAction.LATE_QR.value,
            resolution="late_qr",
            version=Dispute.version + 1,
            updated_at=now,
        )
    )
    return removed


def base64url_encode(value: bytes) -> str:
    """Encode bytes for JSON without padding."""
    return base64.urlsafe_b64encode(value).decode().rstrip("=")


def base64url_decode(value: str, *, maximum: int = 4096) -> bytes:
    """Decode strict, unpadded (or padded) base64url; raise ``ValueError``."""
    if not value or len(value) > maximum or _BASE64URL.fullmatch(value) is None:
        raise ValueError
    unpadded = value.rstrip("=")
    padding = "=" * (-len(unpadded) % 4)
    try:
        return base64.urlsafe_b64decode(unpadded + padding)
    except binascii.Error, ValueError:
        raise ValueError from None


def public_key_bytes(value: str) -> bytes:
    """Decode and validate an Ed25519 public key supplied by a client."""
    try:
        raw = base64url_decode(value, maximum=128)
        if len(raw) != PUBLIC_KEY_SIZE:
            raise ValueError
        _ = Ed25519PublicKey.from_public_bytes(raw)
    except ValueError:
        raise ValueError("invalid Ed25519 public key") from None
    return raw


class SignedOnlinePayload(BaseModel):
    """Fields shared by device-signed online codes."""

    model_config = ConfigDict(extra="forbid")

    presenter_id: UUID
    key_id: UUID
    issued_at: Instant
    nonce: UUID


class QrPayload(SignedOnlinePayload):
    """The version 1 meeting code, signed over its exact UTF-8 bytes."""

    version: Literal[1] = Field(alias="v")
    listing_id: UUID
    interaction_id: UUID


class ConfirmationAction(StrEnum):
    """The meeting or loan stage the participants are confirming."""

    COMPLETE = "complete"
    LOAN_HANDOVER = "loan_handover"
    LOAN_RETURN = "loan_return"


class OfflineQrPayload(BaseModel):
    """The JSON document signed once and delivered later without a network.

    ``version`` is ``2``. ``confirmation_id`` is generated by the showing
    device. It identifies retries after the ``Idempotency-Key`` expires.
    The nonce remains single-use across submissions.
    """

    model_config = ConfigDict(extra="forbid")

    version: Literal[2] = Field(alias="v")
    confirmation_id: UUID
    action: ConfirmationAction
    listing_id: UUID
    interaction_id: UUID
    presenter_id: UUID
    key_id: UUID
    issued_at: Instant
    nonce: UUID


@dataclass(frozen=True)
class QrResult:
    """The completed interaction and the stored scan when one was created."""

    interaction: Interaction
    scan: QrScan | None
    presenter_id: UUID
    scanner_id: UUID
    nonce: UUID
    issued_at: datetime
    received_at: datetime
    mode: str = QrMode.ONLINE.value
    confirmation_id: UUID | None = None


@dataclass(frozen=True)
class CodeIssue:
    """A freshly issued six-digit code; the only place its plaintext exists."""

    interaction: Interaction
    presenter_id: UUID
    code: str
    action: ConfirmationAction
    issued_at: datetime
    expires_at: datetime
    attempts_left: int


@dataclass(frozen=True)
class CodeResult:
    """The interaction after a code was entered."""

    interaction: Interaction
    presenter_id: UUID
    scanner_id: UUID


def decode_signed_payload[Payload: BaseModel](
    encoded: str, model: type[Payload]
) -> tuple[bytes, Payload]:
    """Decode the document without transforming the bytes used for signature checks."""
    try:
        raw = base64url_decode(encoded)
        payload = model.model_validate(json.loads(raw))
    except ValueError:
        raise ProblemError(QR_PAYLOAD_INVALID) from None
    return raw, payload


def decode_payload(encoded: str) -> tuple[bytes, QrPayload]:
    return decode_signed_payload(encoded, QrPayload)


def decode_offline_payload(encoded: str) -> tuple[bytes, OfflineQrPayload]:
    """Decode the version 2 payload, keeping the exact signed bytes."""
    try:
        raw = base64url_decode(encoded)
        document: Any = json.loads(raw)
        payload = OfflineQrPayload.model_validate(document)
    except ValueError, UnicodeDecodeError, json.JSONDecodeError, ValidationError:
        raise ProblemError(QR_PAYLOAD_INVALID) from None
    return raw, payload


def payload_digest(raw: bytes) -> str:
    """The stable digest of the exact signed bytes stored with a scan."""
    return hashlib.sha256(raw).hexdigest()


def verify_signature(key: DeviceKey, raw: bytes, encoded: str) -> None:
    """Verify an Ed25519 signature over the raw payload bytes."""
    try:
        signature = base64url_decode(encoded, maximum=256)
        if len(signature) != SIGNATURE_SIZE:
            raise ValueError
        Ed25519PublicKey.from_public_bytes(bytes(key.public_key)).verify(signature, raw)
    except InvalidSignature, ValueError:
        raise ProblemError(QR_SIGNATURE_INVALID) from None


async def active_signing_key(
    session: AsyncSession, payload: SignedOnlinePayload
) -> DeviceKey:
    """Lock and return the payload's active key of an active session.

    The row lock serializes verification with key replacement and
    revocation. The session itself must still be active: blocking an account
    revokes its sessions, so it also closes QR confirmation.
    """
    key = await session.scalar(
        select(DeviceKey).where(DeviceKey.id == payload.key_id).with_for_update()
    )
    if key is None or key.user_id != payload.presenter_id or key.revoked_at is not None:
        raise ProblemError(QR_KEY_INVALID)
    device = await session.get(Session, key.session_id)
    if device is None or device.user_id != key.user_id or device.revoked_at is not None:
        raise ProblemError(QR_KEY_INVALID)
    return key


async def offline_signing_key(
    session: AsyncSession, payload: OfflineQrPayload
) -> DeviceKey:
    """Lock and return the key that was valid when the offline code was formed.

    A revoked key still verifies a code formed strictly before its
    revocation: a reinstall, sign-out or block cannot invalidate a meeting
    that already happened. The active interval is
    ``[created_at, revoked_at)``: a code formed at the registration instant
    is accepted, a code formed at the revocation instant is refused. The
    same interval rejects every code formed after revocation and every code
    formed before its key was registered, so re-registering a device never
    revives the old key for new codes.
    """
    key = await session.scalar(
        select(DeviceKey).where(DeviceKey.id == payload.key_id).with_for_update()
    )
    if (
        key is None
        or key.user_id != payload.presenter_id
        or key.invalidated_by_recovery
    ):
        raise ProblemError(QR_KEY_INVALID)
    if payload.issued_at < key.created_at:
        raise ProblemError(QR_KEY_INVALID)
    device = await session.get(Session, key.session_id)
    if device is None or device.user_id != key.user_id:
        raise ProblemError(QR_KEY_INVALID)
    revocations = [
        moment for moment in (key.revoked_at, device.revoked_at) if moment is not None
    ]
    if revocations and payload.issued_at >= min(revocations):
        raise ProblemError(QR_KEY_INVALID)
    return key


async def register_device_key(
    session: AsyncSession, user_id: UUID, session_id: UUID, public_key: bytes
) -> DeviceKey:
    """Register a key for the current session and revoke older device keys.

    One active key per session is enforced by a partial unique index. A new
    registration for the same device (reinstall or sign-in recovery) also
    revokes keys of its other sessions, so an old installation cannot keep
    showing valid codes after the device is re-registered.
    """
    now = clock.now()
    current = await session.scalar(
        select(DeviceKey)
        .where(
            DeviceKey.session_id == session_id,
            DeviceKey.revoked_at.is_(None),
        )
        .with_for_update()
    )
    if current is not None and bytes(current.public_key) == public_key:
        return current

    existing = await session.scalar(
        select(DeviceKey).where(DeviceKey.public_key == public_key)
    )
    if existing is not None:
        if (
            existing.user_id == user_id
            and existing.session_id == session_id
            and existing.revoked_at is None
        ):
            return existing
        raise ProblemError(DEVICE_KEY_CONFLICT)

    if current is not None:
        current.revoked_at = now

    device = await session.get(Session, session_id)
    if device is not None:
        siblings = select(Session.id).where(
            Session.user_id == user_id,
            Session.device_id == device.device_id,
        )
        await session.execute(
            update(DeviceKey)
            .where(
                DeviceKey.user_id == user_id,
                DeviceKey.revoked_at.is_(None),
                DeviceKey.session_id.in_(siblings),
            )
            .values(revoked_at=now, updated_at=now)
            .execution_options(synchronize_session="fetch")
        )

    key_id = await session.scalar(
        insert(DeviceKey)
        .values(
            user_id=user_id,
            session_id=session_id,
            public_key=public_key,
            revoked_at=None,
            created_at=now,
            updated_at=now,
        )
        .on_conflict_do_nothing(index_elements=["public_key"])
        .returning(DeviceKey.id)
    )
    if key_id is None:
        raise ProblemError(DEVICE_KEY_CONFLICT)
    key = await session.get(DeviceKey, key_id)
    if key is None:  # pragma: no cover - the insert just returned this id
        raise RuntimeError("registered device key disappeared")
    return key


async def revoke_device_key(session: AsyncSession, session_id: UUID) -> None:
    """Revoke the current session's active key; repeated calls are no-ops."""
    key = await session.scalar(
        select(DeviceKey)
        .where(
            DeviceKey.session_id == session_id,
            DeviceKey.revoked_at.is_(None),
        )
        .with_for_update()
    )
    if key is not None:
        key.revoked_at = clock.now()


async def invalidate_recovered_device_keys(
    session: AsyncSession, user_id: UUID
) -> None:
    """Invalidate all keys, including older keys still in the offline window.

    The caller has revoked the user's sessions and holds their row locks.
    This prevents an old session from registering a key after invalidation.
    """
    now = clock.now()
    await session.execute(
        update(DeviceKey)
        .where(
            DeviceKey.user_id == user_id, DeviceKey.invalidated_by_recovery.is_(False)
        )
        .values(
            revoked_at=func.coalesce(DeviceKey.revoked_at, now),
            invalidated_by_recovery=True,
            updated_at=now,
        )
    )


def _two_participants(
    listing: Listing, interaction: Interaction, presenter_id: UUID, scanner_id: UUID
) -> None:
    author_id = listing.author_id
    participant_id = interaction.participant_id
    if author_id == participant_id:
        raise ProblemError(QR_NOT_PARTICIPANT)
    if scanner_id not in (author_id, participant_id):
        raise ProblemError(QR_NOT_PARTICIPANT)
    if presenter_id not in (author_id, participant_id):
        raise ProblemError(QR_NOT_PARTICIPANT)
    if presenter_id == scanner_id:
        raise ProblemError(QR_SAME_PARTICIPANT)


def check_online_time(
    payload: SignedOnlinePayload, *, ttl: timedelta, clock_skew: timedelta
) -> datetime:
    """Accept ``-clock_skew <= now - issued_at <= ttl``, bounds included."""
    now = clock.now()
    delta = now - payload.issued_at
    if delta > ttl:
        raise ProblemError(QR_EXPIRED)
    if delta < -clock_skew:
        raise ProblemError(QR_NOT_YET_VALID)
    return now


async def _load_interaction(
    session: AsyncSession, listing_id: UUID, interaction_id: UUID
) -> tuple[Listing, Interaction]:
    listing = await locked(session, listing_id)
    # The listing row lock serializes every interaction mutation; FOR UPDATE
    # on the interaction would hit the nullable side of its eager joins.
    interaction = await session.scalar(
        select(Interaction).where(Interaction.id == interaction_id)
    )
    if interaction is None or interaction.listing_id != listing.id:
        raise ProblemError(NOT_FOUND)
    return listing, interaction


async def _existing_scan(session: AsyncSession, nonce: UUID) -> QrScan | None:
    return await session.scalar(select(QrScan).where(QrScan.nonce == nonce))


def _participant_pair(listing: Listing, interaction: Interaction) -> tuple[UUID, UUID]:
    """Return the author and participant of a valid two-person interaction."""
    author_id = listing.author_id
    participant_id = interaction.participant_id
    if author_id == participant_id:
        raise ProblemError(CODE_NOT_PARTICIPANT)
    return author_id, participant_id


def _code_digest(settings: Settings, interaction_id: UUID, code: str) -> str:
    """Keyed hash of a code; the database never stores the plaintext."""
    return digest(settings, f"confirmation-code:{interaction_id}:{code}")


def _check_action_kind(
    listing: Listing, action: ConfirmationAction, *, six_digit: bool = False
) -> None:
    if listing.kind not in QR_COMPLETION_KINDS:
        raise ProblemError(CODE_UNAVAILABLE if six_digit else QR_UNAVAILABLE)
    if listing.kind == "loan" and action == ConfirmationAction.COMPLETE:
        raise ProblemError(
            CODE_STAGE_UNAVAILABLE if six_digit else QR_LOAN_ACTION_REQUIRED
        )
    if listing.kind != "loan" and action != ConfirmationAction.COMPLETE:
        raise ProblemError(CODE_STAGE_UNAVAILABLE if six_digit else QR_UNAVAILABLE)


def _check_action_stage(
    listing: Listing,
    interaction: Interaction,
    action: ConfirmationAction,
    *,
    six_digit: bool = False,
) -> None:
    if listing.kind == "purchase":
        if (
            interaction.stage == PURCHASE_PAID
            or interaction.status == InteractionStatus.COMPLETED
        ):
            return
    elif interaction.stage is None:
        return
    elif interaction.stage == LoanStage.ISSUED.value:
        if action == ConfirmationAction.LOAN_RETURN:
            return
        if action == ConfirmationAction.LOAN_HANDOVER and not six_digit:
            raise ProblemError(QR_LOAN_ALREADY_ISSUED)
    raise ProblemError(CODE_STAGE_UNAVAILABLE if six_digit else QR_STAGE_UNAVAILABLE)


async def _apply_loan_action(  # noqa: PLR0913 - trusted confirmation details
    session: AsyncSession,
    listing: Listing,
    interaction: Interaction,
    scanner_id: UUID,
    *,
    action: ConfirmationAction,
    details: dict[str, Any],
    settings: Settings,
    offline_qr: bool = False,
) -> None:
    """Apply a verified loan confirmation under the listing lock."""
    if action == ConfirmationAction.LOAN_HANDOVER:
        await hand_over_loan(
            session,
            listing,
            interaction,
            scanner_id,
            settings=settings,
            details=details,
            offline_qr=offline_qr,
        )
        return
    if interaction.stage is None:
        details["handover_confirmed_by_return"] = True
    if interaction.return_due_at is not None:
        details["return_due_at"] = interaction.return_due_at.isoformat()
        details["overdue"] = interaction.overdue
    await transition(
        session,
        listing,
        interaction,
        InteractionStatus.COMPLETED,
        scanner_id,
        settings=settings,
        completion_method=CompletionMethod.QR,
        action="loan_returned",
        details=details,
        offline_qr=offline_qr,
    )


async def _code_rows(
    session: AsyncSession, interaction_id: UUID
) -> dict[UUID, ConfirmationCode]:
    rows = await session.scalars(
        select(ConfirmationCode).where(
            ConfirmationCode.interaction_id == interaction_id
        )
    )
    return {row.presenter_id: row for row in rows}


def _new_code(
    settings: Settings, interaction_id: UUID, rows: dict[UUID, ConfirmationCode]
) -> tuple[str, str]:
    """Keep the new code distinct from both participants' previous codes."""
    upper = 10**CONFIRMATION_CODE_LENGTH
    previous = {row.code_hash for row in rows.values()}
    while True:
        code = f"{secrets.randbelow(upper):0{CONFIRMATION_CODE_LENGTH}d}"
        code_hash = _code_digest(settings, interaction_id, code)
        if code_hash not in previous:
            return code, code_hash


async def issue_confirmation_code(  # noqa: PLR0913 - request parts
    session: AsyncSession,
    listing_id: UUID,
    interaction_id: UUID,
    presenter_id: UUID,
    settings: Settings,
    *,
    action: ConfirmationAction,
) -> CodeIssue:
    """Issue a code for one presenter, keeping the interaction's attempt budget."""
    listing, interaction = await _load_interaction(session, listing_id, interaction_id)
    if presenter_id not in _participant_pair(listing, interaction):
        raise ProblemError(CODE_NOT_PARTICIPANT)
    _check_action_kind(listing, action, six_digit=True)
    if interaction.status == InteractionStatus.COMPLETED:
        raise ProblemError(CODE_ALREADY_COMPLETED)
    if interaction.status != InteractionStatus.ACCEPTED:
        raise ProblemError(CODE_NOT_ACCEPTED)
    _check_action_stage(listing, interaction, action, six_digit=True)

    rows = await _code_rows(session, interaction.id)
    attempts_left = settings.confirmation_code_max_attempts - sum(
        row.attempts for row in rows.values()
    )
    if attempts_left <= 0:
        raise ProblemError(CODE_ATTEMPTS_EXCEEDED)
    now = clock.now()
    code, code_hash = _new_code(settings, interaction.id, rows)
    expires_at = now + settings.confirmation_code_ttl
    row = rows.get(presenter_id)
    if row is None:
        row = ConfirmationCode(
            listing_id=listing.id,
            interaction_id=interaction.id,
            presenter_id=presenter_id,
            attempts=0,
            created_at=now,
        )
        session.add(row)
    row.action = action
    row.code_hash = code_hash
    row.issued_at = now
    row.expires_at = expires_at
    row.consumed_at = None
    row.updated_at = now

    return CodeIssue(
        interaction=interaction,
        presenter_id=presenter_id,
        code=code,
        action=action,
        issued_at=now,
        expires_at=expires_at,
        attempts_left=attempts_left,
    )


async def _check_code_attempt(  # noqa: PLR0913, PLR0917 - request parts
    session: AsyncSession,
    settings: Settings,
    interaction: Interaction,
    code: str,
    scanner_id: UUID,
    presenter_id: UUID,
) -> ConfirmationCode:
    """Check the other participant's code with the listing already locked."""
    now = clock.now()
    expected = _code_digest(settings, interaction.id, code)
    rows = await _code_rows(session, interaction.id)
    own = rows.get(scanner_id)
    if own is not None and hmac.compare_digest(own.code_hash, expected):
        raise ProblemError(CODE_SAME_PARTICIPANT)
    row = rows.get(presenter_id)
    if row is None:
        raise ProblemError(CODE_INVALID)
    matched = hmac.compare_digest(row.code_hash, expected)
    if row.consumed_at is not None:
        if matched and interaction.status == InteractionStatus.COMPLETED:
            return row
        raise ProblemError(CODE_INVALID)
    if row.expires_at <= now:
        raise ProblemError(CODE_EXPIRED)
    attempts_left = settings.confirmation_code_max_attempts - sum(
        entry.attempts for entry in rows.values()
    )
    if attempts_left <= 0:
        raise ProblemError(CODE_ATTEMPTS_EXCEEDED)
    if not matched:
        row.attempts += 1
        row.updated_at = now
        raise ProblemError(
            CODE_ATTEMPTS_EXCEEDED if attempts_left == 1 else CODE_INVALID
        )
    return row


async def confirm_with_code(  # noqa: PLR0913, PLR0917 - request parts
    session: AsyncSession,
    listing_id: UUID,
    interaction_id: UUID,
    scanner_id: UUID,
    code: str,
    settings: Settings,
) -> CodeResult:
    """Check and atomically apply the action stored for the six-digit code."""
    if (
        len(code) != CONFIRMATION_CODE_LENGTH
        or not code.isascii()
        or not code.isdigit()
    ):
        raise ProblemError(CODE_INVALID)
    listing, interaction = await _load_interaction(session, listing_id, interaction_id)
    author_id, participant_id = _participant_pair(listing, interaction)
    if scanner_id not in (author_id, participant_id):
        raise ProblemError(CODE_NOT_PARTICIPANT)
    if listing.kind not in QR_COMPLETION_KINDS:
        raise ProblemError(CODE_UNAVAILABLE)
    if listing.kind != "loan":
        _check_action_stage(
            listing, interaction, ConfirmationAction.COMPLETE, six_digit=True
        )
    presenter_id = participant_id if scanner_id == author_id else author_id
    result = CodeResult(interaction, presenter_id, scanner_id)
    completed = interaction.status == InteractionStatus.COMPLETED
    if completed:
        if interaction.completion_method != CompletionMethod.QR.value:
            raise ProblemError(CODE_ALREADY_COMPLETED)
        if listing.kind != "loan":
            return result
    elif interaction.status != InteractionStatus.ACCEPTED:
        raise ProblemError(CODE_NOT_ACCEPTED)

    row = await _check_code_attempt(
        session,
        settings,
        interaction,
        code,
        scanner_id,
        presenter_id,
    )
    action = ConfirmationAction(row.action)
    _check_action_kind(listing, action, six_digit=True)
    if completed:
        return result
    _check_action_stage(listing, interaction, action, six_digit=True)
    now = clock.now()
    row.consumed_at = row.updated_at = now
    details = {
        "method": "code",
        "presenter_id": str(presenter_id),
        "scanner_id": str(scanner_id),
        "code_id": str(row.id),
        "received_at": now.isoformat(),
    }
    if action != ConfirmationAction.COMPLETE:
        await _apply_loan_action(
            session,
            listing,
            interaction,
            scanner_id,
            action=action,
            details=details,
            settings=settings,
        )
    else:
        await transition(
            session,
            listing,
            interaction,
            InteractionStatus.COMPLETED,
            scanner_id,
            settings=settings,
            completion_method=CompletionMethod.QR,
            action="code_completed",
            details=details,
        )
    return result


def qr_result(
    interaction: Interaction,
    scan: QrScan | None,
    payload: QrPayload,
    scanner_id: UUID,
    now: datetime,
) -> QrResult:
    """Build the response data for a successful or replayed confirmation."""
    received_at = scan.received_at if scan is not None else now
    return QrResult(
        interaction=interaction,
        scan=scan,
        presenter_id=payload.presenter_id,
        scanner_id=scanner_id,
        nonce=payload.nonce,
        issued_at=payload.issued_at,
        received_at=received_at,
        mode=QrMode.ONLINE.value,
    )


@dataclass(frozen=True)
class VerifiedOnlineCode:
    """An online code that passed the shared payload, time and key checks."""

    listing: Listing
    interaction: Interaction
    payload: QrPayload
    key: DeviceKey
    now: datetime


async def verify_online_code(  # noqa: PLR0913, PLR0917 - request parts
    session: AsyncSession,
    settings: Settings,
    listing_id: UUID,
    interaction_id: UUID,
    scanner_id: UUID,
    payload_encoded: str,
    signature_encoded: str,
) -> VerifiedOnlineCode:
    """Run the shared checks of every signed online confirmation.

    The payload names the interaction, the showing participant, the device
    key, the issue time and a one-time nonce; the signature covers its exact
    bytes and the scanner must be the other participant. Scenarios differ
    only in what they do with a verified code, never in how they trust it.
    """
    raw, payload = decode_payload(payload_encoded)
    if payload.listing_id != listing_id or payload.interaction_id != interaction_id:
        raise ProblemError(QR_PAYLOAD_INVALID)
    now = check_online_time(
        payload, ttl=settings.qr_online_ttl, clock_skew=settings.qr_clock_skew
    )
    listing, interaction = await _load_interaction(session, listing_id, interaction_id)
    _two_participants(listing, interaction, payload.presenter_id, scanner_id)
    key = await active_signing_key(session, payload)
    verify_signature(key, raw, signature_encoded)
    # A one-time nonce is never accepted twice, even for the same payload.
    # A genuine retry carries the same Idempotency-Key and is answered by the
    # stored idempotent response before this handler runs.
    if await _existing_scan(session, payload.nonce) is not None:
        raise ProblemError(QR_NONCE_REUSED)
    return VerifiedOnlineCode(listing, interaction, payload, key, now)


async def store_online_scan(
    session: AsyncSession,
    code: VerifiedOnlineCode,
    scanner_id: UUID,
    *,
    result: str,
) -> QrScan:
    """Persist the single-use scan row in the caller's transaction."""
    payload = code.payload
    now = code.now
    scan_id = await session.scalar(
        insert(QrScan)
        .values(
            listing_id=code.listing.id,
            interaction_id=code.interaction.id,
            device_key_id=code.key.id,
            presenter_id=payload.presenter_id,
            scanner_id=scanner_id,
            nonce=payload.nonce,
            issued_at=payload.issued_at,
            received_at=now,
            mode=QrMode.ONLINE.value,
            result=result,
            created_at=now,
            updated_at=now,
        )
        .on_conflict_do_nothing(index_elements=["nonce"])
        .returning(QrScan.id)
    )
    if scan_id is None:
        # Another interaction raced for the same one-time nonce.
        raise ProblemError(QR_NONCE_REUSED)
    scan = await session.get(QrScan, scan_id)
    if scan is None:  # pragma: no cover - the insert just returned this id
        raise RuntimeError("QR scan disappeared")
    return scan


def scan_details(code: VerifiedOnlineCode, scanner_id: UUID) -> dict[str, Any]:
    """Journal details of a scan; they never contain user-written text."""
    payload = code.payload
    return {
        "method": CompletionMethod.QR.value,
        "presenter_id": str(payload.presenter_id),
        "scanner_id": str(scanner_id),
        "device_key_id": str(code.key.id),
        "nonce": str(payload.nonce),
        "issued_at": payload.issued_at.isoformat(),
        "received_at": code.now.isoformat(),
    }


async def confirm_with_qr(  # noqa: PLR0913, PLR0917 - request parts
    session: AsyncSession,
    listing_id: UUID,
    interaction_id: UUID,
    scanner_id: UUID,
    payload_encoded: str,
    signature_encoded: str,
    settings: Settings,
    *,
    action: ConfirmationAction = ConfirmationAction.COMPLETE,
) -> QrResult:
    """Verify and atomically apply an online QR confirmation.

    The listing row lock serializes scans with cancellation, no-meeting
    completion and each other. The scan row, the interaction update, its
    journal event and the outbox message commit or roll back together.
    """
    code = await verify_online_code(
        session,
        settings,
        listing_id,
        interaction_id,
        scanner_id,
        payload_encoded,
        signature_encoded,
    )
    listing = code.listing
    interaction = code.interaction
    payload = code.payload
    now = code.now
    _check_action_kind(listing, action)
    status = InteractionStatus(interaction.status)
    if status == InteractionStatus.COMPLETED:
        if interaction.completion_method == CompletionMethod.QR.value:
            return qr_result(interaction, None, payload, scanner_id, now)
        raise ProblemError(QR_ALREADY_COMPLETED)
    _check_action_stage(listing, interaction, action)
    if action != ConfirmationAction.COMPLETE:
        if (
            status == InteractionStatus.NO_SHOW
            and action == ConfirmationAction.LOAN_RETURN
        ):
            raise ProblemError(QR_LOAN_RETURN_MARKED)
        if status != InteractionStatus.ACCEPTED:
            raise ProblemError(QR_NOT_ACCEPTED)
        scan = await store_online_scan(
            session,
            code,
            scanner_id,
            result=_scan_result(action),
        )
        details = scan_details(code, scanner_id)
        if action == ConfirmationAction.LOAN_HANDOVER:
            details["result"] = scan.result
        await _apply_loan_action(
            session,
            listing,
            interaction,
            scanner_id,
            action=action,
            details=details,
            settings=settings,
        )
        return qr_result(interaction, scan, payload, scanner_id, now)

    late_mark = await _late_no_show(session, interaction, payload.issued_at)
    scan = await store_online_scan(session, code, scanner_id, result="completed")
    details = scan_details(code, scanner_id)
    event_action = "qr_completed"
    if late_mark is not None:
        details["no_show_at"] = late_mark.isoformat()
        details["lifted_no_show_ids"] = [
            str(value) for value in await _lift_no_show(session, interaction.id, now)
        ]
        event_action = "qr_completed_after_no_show"
    await transition(
        session,
        listing,
        interaction,
        InteractionStatus.COMPLETED,
        scanner_id,
        settings=settings,
        completion_method=CompletionMethod.QR,
        action=event_action,
        details=details,
    )
    return qr_result(interaction, scan, payload, scanner_id, now)


def _scan_result(action: ConfirmationAction) -> str:
    return (
        "stage_advanced" if action == ConfirmationAction.LOAN_HANDOVER else "completed"
    )


async def _late_no_show(
    session: AsyncSession, interaction: Interaction, issued_at: datetime
) -> datetime | None:
    """A final QR code formed before a no-show can still confirm the meeting."""
    if interaction.status == InteractionStatus.ACCEPTED:
        return None
    if interaction.status != InteractionStatus.NO_SHOW:
        raise ProblemError(QR_NOT_ACCEPTED)
    marked_at = await no_showed_at(session, interaction.id)
    if marked_at is None:
        raise ProblemError(QR_NOT_ACCEPTED)
    if issued_at >= marked_at:
        raise ProblemError(QR_AFTER_NO_SHOW)
    return marked_at


def _check_offline_time(
    payload: OfflineQrPayload,
    accepted: datetime,
    received_at: datetime,
    settings: Settings,
) -> None:
    """Accept ``accepted_at <= issued_at <= received_at`` and age <= ttl.

    All three bounds are inclusive. The device clock is not trusted on its
    own: the journal acceptance time and the server receipt time bracket it.
    """
    if payload.issued_at > received_at:
        raise ProblemError(QR_ISSUED_IN_FUTURE)
    if payload.issued_at < accepted:
        raise ProblemError(QR_BEFORE_ACCEPTANCE)
    if received_at - payload.issued_at > settings.qr_offline_ttl:
        raise ProblemError(QR_EXPIRED)


async def _scan_by_confirmation(
    session: AsyncSession, confirmation_id: UUID
) -> QrScan | None:
    return await session.scalar(
        select(QrScan).where(QrScan.confirmation_id == confirmation_id)
    )


def _matches_offline_scan(  # noqa: PLR0913, PLR0917 - submission parts
    scan: QrScan,
    payload: OfflineQrPayload,
    scanner_id: UUID,
    listing_id: UUID,
    interaction_id: UUID,
    digest: str,
) -> bool:
    """Whether a stored row is exactly the submission being repeated."""
    return (
        scan.mode == QrMode.OFFLINE
        and scan.confirmation_id == payload.confirmation_id
        and scan.listing_id == listing_id
        and scan.interaction_id == interaction_id
        and scan.device_key_id == payload.key_id
        and scan.presenter_id == payload.presenter_id
        and scan.scanner_id == scanner_id
        and scan.nonce == payload.nonce
        and scan.issued_at == payload.issued_at
        and scan.payload_hash == digest
    )


def _reject_offline_repeat(
    scan: QrScan,
    payload: OfflineQrPayload,
    scanner_id: UUID,
    payload_hash: str,
) -> None:
    if not _matches_offline_scan(
        scan,
        payload,
        scanner_id,
        payload.listing_id,
        payload.interaction_id,
        payload_hash,
    ):
        raise ProblemError(QR_CONFIRMATION_CONFLICT)
    raise ProblemError(QR_ALREADY_CONFIRMED)


async def complete_offline_qr(  # noqa: PLR0913, PLR0917 - submission parts
    session: AsyncSession,
    listing: Listing,
    interaction: Interaction,
    payload: OfflineQrPayload,
    key: DeviceKey,
    scanner_id: UUID,
    received_at: datetime,
    digest: str,
    settings: Settings,
    *,
    no_show_at: datetime | None = None,
) -> QrResult:
    """Store the scan and apply its action in the caller's transaction."""
    scan_id = await session.scalar(
        insert(QrScan)
        .values(
            listing_id=listing.id,
            interaction_id=interaction.id,
            device_key_id=key.id,
            presenter_id=payload.presenter_id,
            scanner_id=scanner_id,
            nonce=payload.nonce,
            issued_at=payload.issued_at,
            received_at=received_at,
            mode=QrMode.OFFLINE.value,
            confirmation_id=payload.confirmation_id,
            payload_hash=digest,
            result=_scan_result(payload.action),
            created_at=received_at,
            updated_at=received_at,
        )
        .on_conflict_do_nothing()
        .returning(QrScan.id)
    )
    if scan_id is None:
        existing = await _scan_by_confirmation(session, payload.confirmation_id)
        if existing is not None:
            _reject_offline_repeat(existing, payload, scanner_id, digest)
        raise ProblemError(QR_NONCE_REUSED)
    scan = await session.get(QrScan, scan_id)
    if scan is None:  # pragma: no cover - the insert just returned this id
        raise RuntimeError("offline QR scan disappeared")

    details: dict[str, Any] = {
        "method": CompletionMethod.QR.value,
        "mode": QrMode.OFFLINE.value,
        "presenter_id": str(payload.presenter_id),
        "scanner_id": str(scanner_id),
        "device_key_id": str(key.id),
        "confirmation_id": str(payload.confirmation_id),
        "nonce": str(payload.nonce),
        "issued_at": payload.issued_at.isoformat(),
        "received_at": received_at.isoformat(),
    }
    if payload.action == ConfirmationAction.COMPLETE:
        action = "qr_completed"
        if no_show_at is not None:
            details["no_show_at"] = no_show_at.isoformat()
            details["lifted_no_show_ids"] = [
                str(value)
                for value in await _lift_no_show(session, interaction.id, received_at)
            ]
            action = "qr_completed_after_no_show"
        await transition(
            session,
            listing,
            interaction,
            InteractionStatus.COMPLETED,
            scanner_id,
            settings=settings,
            completion_method=CompletionMethod.QR,
            action=action,
            details=details,
            offline_qr=True,
        )
    else:
        await _apply_loan_action(
            session,
            listing,
            interaction,
            scanner_id,
            action=payload.action,
            details=details,
            settings=settings,
            offline_qr=True,
        )
    return QrResult(
        interaction=interaction,
        scan=scan,
        presenter_id=payload.presenter_id,
        scanner_id=scanner_id,
        nonce=payload.nonce,
        issued_at=payload.issued_at,
        received_at=received_at,
        mode=QrMode.OFFLINE.value,
        confirmation_id=payload.confirmation_id,
    )


async def confirm_with_offline_qr(  # noqa: PLR0913, PLR0917 - request
    session: AsyncSession,
    listing_id: UUID,
    interaction_id: UUID,
    scanner_id: UUID,
    payload_encoded: str,
    signature_encoded: str,
    settings: Settings,
) -> QrResult:
    """Verify a delayed signed QR code and apply its recorded action."""
    raw, payload = decode_offline_payload(payload_encoded)
    if payload.listing_id != listing_id or payload.interaction_id != interaction_id:
        raise ProblemError(QR_PAYLOAD_INVALID)
    received_at = clock.now()
    digest = payload_digest(raw)
    key = await offline_signing_key(session, payload)
    verify_signature(key, raw, signature_encoded)
    listing, interaction = await _load_interaction(session, listing_id, interaction_id)
    _two_participants(listing, interaction, payload.presenter_id, scanner_id)

    existing = await _scan_by_confirmation(session, payload.confirmation_id)
    if existing is not None:
        _reject_offline_repeat(existing, payload, scanner_id, digest)
    if await _existing_scan(session, payload.nonce) is not None:
        raise ProblemError(QR_NONCE_REUSED)
    _check_action_kind(listing, payload.action)

    status = InteractionStatus(interaction.status)
    if status == InteractionStatus.COMPLETED:
        if interaction.completion_method == CompletionMethod.QR.value:
            raise ProblemError(QR_ALREADY_CONFIRMED)
        raise ProblemError(QR_ALREADY_COMPLETED)
    if (
        status == InteractionStatus.NO_SHOW
        and payload.action == ConfirmationAction.LOAN_RETURN
    ):
        raise ProblemError(QR_LOAN_RETURN_MARKED)
    if status != InteractionStatus.ACCEPTED and (
        status != InteractionStatus.NO_SHOW
        or payload.action != ConfirmationAction.COMPLETE
    ):
        raise ProblemError(QR_NOT_ACCEPTED)
    _check_action_stage(listing, interaction, payload.action)
    accepted = await accepted_at(session, interaction.id)
    if accepted is None:
        raise ProblemError(QR_ACCEPTANCE_UNKNOWN)
    _check_offline_time(payload, accepted, received_at, settings)
    late_mark = await _late_no_show(session, interaction, payload.issued_at)
    return await complete_offline_qr(
        session,
        listing,
        interaction,
        payload,
        key,
        scanner_id,
        received_at,
        digest,
        settings,
        no_show_at=late_mark,
    )


@on_account_anonymized
async def erase_device_history(session: AsyncSession, event: AccountAnonymized) -> None:
    # Attendance and completed interactions keep their own receipts. A scan
    # carries a device fingerprint and would prevent deleting the device key.
    await session.execute(
        delete(QrScan).where(
            or_(
                QrScan.presenter_id == event.user_id, QrScan.scanner_id == event.user_id
            )
        )
    )
