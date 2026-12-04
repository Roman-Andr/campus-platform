"""Area claims, proof lifecycle and membership checks."""

from collections.abc import Mapping
from datetime import datetime, timedelta
from enum import StrEnum
from uuid import UUID
from zoneinfo import ZoneInfo

from sqlalchemy import (
    CheckConstraint,
    ForeignKey,
    String,
    UniqueConstraint,
    and_,
    or_,
    select,
)
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import InstrumentedAttribute, Mapped, mapped_column
from sqlalchemy.sql import ColumnElement

from campus.core import clock
from campus.core.audit import AuditRecord, record_action
from campus.core.config import Settings
from campus.core.db import Entity
from campus.core.deadlines import deadline_handlers, schedule_deadline
from campus.core.i18n import N_
from campus.core.jobs import JobInfo
from campus.core.web import ProblemError, ProblemType
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity.models import User
from campus.modules.university import AccountType, City

AFFILIATION_REQUIRED = ProblemType(
    "affiliation_required", 403, N_("Confirmed area affiliation is required.")
)
AFFILIATION_CHANGED = ProblemType(
    "affiliation_changed", 409, N_("The area claim has changed.")
)
AFFILIATION_STATE_CONFLICT = ProblemType(
    "affiliation_state_conflict",
    409,
    N_("The affiliation cannot be changed in its current state."),
)
MANUAL_REVOCATION = "identity.affiliation.revoked"
REVOCATION_NOTIFICATION = "identity.affiliation_revoked"
AFFILIATION_REVOKED = N_(
    "Your area affiliation was revoked. You can appeal the decision."
)
REMIND = "identity.affiliation.remind"
EXPIRE = "identity.affiliation.expire"
REMINDER_TYPE = "identity.dormitory_renewal"
RENEW_DORMITORY = N_(
    "Renew your dormitory affiliation before the confirmation window closes."
)


class AreaKind(StrEnum):
    DORMITORY = "dormitory"
    FACULTY = "faculty"


class AffiliationState(StrEnum):
    CLAIMED = "claimed"
    CONFIRMED = "confirmed"
    EXPIRED = "expired"
    REVOKED = "revoked"


class ConfirmationChannel(StrEnum):
    LIST = "list"
    HEADMAN = "headman"
    ADMINISTRATOR = "administrator"


class Affiliation(Entity):
    """The current claim per user and kind. The audit journal retains history."""

    __tablename__ = "identity_affiliation"
    __table_args__ = (
        UniqueConstraint("user_id", "kind"),
        CheckConstraint(
            "(kind = 'dormitory' AND dormitory_id IS NOT NULL AND faculty_id IS NULL)"
            " OR (kind = 'faculty' AND faculty_id IS NOT NULL"
            " AND dormitory_id IS NULL)",
            name="area",
        ),
        CheckConstraint(
            "state IN ('claimed', 'confirmed', 'expired', 'revoked')", name="state"
        ),
        CheckConstraint(
            "channel IN ('list', 'headman', 'administrator')", name="channel"
        ),
        CheckConstraint(
            "(state <> 'confirmed' OR confirmed_at IS NOT NULL)"
            " AND ((confirmed_at IS NULL AND channel IS NULL AND expires_at IS NULL"
            " AND confirmed_by IS NULL) OR"
            " (confirmed_at IS NOT NULL AND channel IS NOT NULL"
            " AND ((kind = 'dormitory') = (expires_at IS NOT NULL))))"
            " AND ((state = 'revoked') = (revocation_reason IS NOT NULL))",
            name="proof",
        ),
    )

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE")
    )
    kind: Mapped[str] = mapped_column(String(9))
    dormitory_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("university_dormitory.id", ondelete="RESTRICT")
    )
    faculty_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("university_faculty.id", ondelete="RESTRICT")
    )
    state: Mapped[str] = mapped_column(String(9))
    channel: Mapped[str | None] = mapped_column(String(16))
    confirmed_by: Mapped[UUID | None] = mapped_column(
        ForeignKey("identity_user.id", ondelete="SET NULL")
    )
    confirmed_at: Mapped[datetime | None]
    expires_at: Mapped[datetime | None]
    reminded_for: Mapped[datetime | None]
    revocation_reason: Mapped[str | None] = mapped_column(String(1000))
    revocation_audit_id: Mapped[UUID | None]

    @property
    def area_id(self) -> UUID:
        area_id = self.dormitory_id or self.faculty_id
        assert area_id is not None  # noqa: S101 - enforced by the area constraint
        return area_id

    def effective_state(self) -> AffiliationState:
        if (
            self.state == AffiliationState.CONFIRMED
            and self.expires_at is not None
            and self.expires_at <= clock.now()
        ):
            return AffiliationState.EXPIRED
        return AffiliationState(self.state)


async def lock_affiliation_user(session: AsyncSession, user_id: UUID) -> User:
    """Serialize changes to the profile, proofs and scoped role assignments."""
    user = await session.get(
        User, user_id, with_for_update=True, populate_existing=True
    )
    if user is None or user.anonymized_at is not None:
        raise ProblemError(NOT_FOUND)
    return user


async def user_affiliations(session: AsyncSession, user_id: UUID) -> list[Affiliation]:
    return list(
        await session.scalars(select(Affiliation).where(Affiliation.user_id == user_id))
    )


def confirmed_area_filters(
    dormitory_id: UUID | InstrumentedAttribute[UUID | None] | None,
    faculty_id: UUID | InstrumentedAttribute[UUID | None] | None,
) -> tuple[ColumnElement[bool], ...]:
    """Current proofs of membership that agree with the user's profile."""
    return (
        Affiliation.state == AffiliationState.CONFIRMED,
        or_(Affiliation.expires_at.is_(None), Affiliation.expires_at > clock.now()),
        or_(
            and_(
                Affiliation.kind == AreaKind.DORMITORY,
                Affiliation.dormitory_id == dormitory_id,
            ),
            and_(
                Affiliation.kind == AreaKind.FACULTY,
                Affiliation.faculty_id == faculty_id,
            ),
        ),
    )


async def confirmed_areas(session: AsyncSession, user: User) -> dict[AreaKind, UUID]:
    """Current, unexpired memberships agreeing with the profile."""
    rows = await session.scalars(
        select(Affiliation).where(
            Affiliation.user_id == user.id,
            *confirmed_area_filters(user.dormitory_id, user.faculty_id),
        )
    )
    return {AreaKind(row.kind): row.area_id for row in rows}


async def _record(  # noqa: PLR0913 - audit metadata
    session: AsyncSession,
    row: Affiliation,
    state: AffiliationState,
    *,
    actor_id: UUID | None,
    reason: str | None = None,
    details: Mapping[str, str] | None = None,
) -> AuditRecord:
    before = {"state": row.state} if row.state != state else None
    row.state = state
    row.revocation_reason = reason
    row.revocation_audit_id = None
    return await record_action(
        session,
        actor_id=actor_id,
        action=f"identity.affiliation.{state}",
        object_type="affiliation",
        object_id=row.id,
        participant_ids=[row.user_id],
        before=before,
        after={
            "kind": row.kind,
            "area_id": row.area_id,
            "state": state,
            "channel": row.channel,
            "confirmed_at": row.confirmed_at,
            "confirmed_by": row.confirmed_by,
            "expires_at": row.expires_at,
        },
        reason=reason,
        details=details,
    )


async def replace_affiliation_claims(
    session: AsyncSession, user: User, places: Mapping[AreaKind, UUID | None]
) -> None:
    """Synchronize claims while the caller holds the profile row lock."""
    current = {row.kind: row for row in await user_affiliations(session, user.id)}
    for kind, area_id in places.items():
        row = current.get(kind)
        if row is not None:
            if row.area_id == area_id:
                continue
            await _record(
                session,
                row,
                AffiliationState.REVOKED,
                actor_id=user.id,
                reason="profile_area_changed",
            )
            await session.delete(row)
            await session.flush()
        if area_id is not None:
            row = Affiliation(
                user_id=user.id,
                kind=kind,
                dormitory_id=area_id if kind == AreaKind.DORMITORY else None,
                faculty_id=area_id if kind == AreaKind.FACULTY else None,
                state=AffiliationState.CLAIMED,
            )
            session.add(row)
            await session.flush()
            if user.city_id is not None:
                await _record(session, row, AffiliationState.CLAIMED, actor_id=user.id)


async def revoke_user_affiliations(session: AsyncSession, *, user_id: UUID) -> None:
    """Revoke active proofs in the caller's annual status transition.

    Use the same transaction as the account-type change and role revocation.
    Repeating the operation adds no audit records.
    """
    await lock_affiliation_user(session, user_id)
    for row in await user_affiliations(session, user_id):
        if row.state == AffiliationState.CONFIRMED:
            await _record(
                session,
                row,
                AffiliationState.REVOKED,
                actor_id=None,
                reason="graduated",
            )


def _renewal_window(
    now: datetime, timezone: str, settings: Settings
) -> tuple[datetime, datetime]:
    local = now.astimezone(ZoneInfo(timezone))
    month, day = settings.status_window_start
    year = local.year + ((local.month, local.day) >= (month, day))
    start = datetime(year, month, day, tzinfo=local.tzinfo)
    end_month, end_day = settings.status_window_end
    end = datetime(year, end_month, end_day, tzinfo=local.tzinfo) + timedelta(days=1)
    return start, end


async def current_affiliation(
    session: AsyncSession, user: User, claim_id: UUID
) -> Affiliation:
    row = await session.get(Affiliation, claim_id, populate_existing=True)
    if (
        row is None
        or row.user_id != user.id
        or row.area_id != getattr(user, f"{row.kind}_id")
        or user.account_type not in (AccountType.STUDENT, AccountType.EMPLOYEE)
    ):
        raise ProblemError(AFFILIATION_CHANGED)
    return row


async def _dormitory_window(
    session: AsyncSession, user: User, now: datetime, settings: Settings
) -> tuple[datetime, datetime]:
    city = await session.get(City, user.city_id)
    assert city is not None  # noqa: S101 - a dormitory belongs to the profile city
    return _renewal_window(now, city.timezone, settings)


async def require_confirmable(
    session: AsyncSession, user: User, row: Affiliation, settings: Settings
) -> None:
    state = row.effective_state()
    if state in (AffiliationState.CLAIMED, AffiliationState.EXPIRED):
        return
    if state == AffiliationState.CONFIRMED and row.kind == AreaKind.DORMITORY:
        _, expires_at = await _dormitory_window(session, user, clock.now(), settings)
        if expires_at != row.expires_at:
            return
    raise ProblemError(AFFILIATION_STATE_CONFLICT)


async def confirm_affiliation(  # noqa: PLR0913 - identification and trusted evidence
    session: AsyncSession,
    *,
    user_id: UUID,
    claim_id: UUID,
    channel: ConfirmationChannel,
    actor_id: UUID | None,
    settings: Settings,
    document_type: str | None = None,
    appeal_decision_id: UUID | None = None,
) -> Affiliation:
    """Apply trusted proof to a specific current claim; channel checks are upstream."""
    user = await lock_affiliation_user(session, user_id)
    row = await current_affiliation(session, user, claim_id)
    if appeal_decision_id != row.revocation_audit_id:
        raise ProblemError(AFFILIATION_STATE_CONFLICT)
    now = clock.now()
    window = None
    if row.kind == AreaKind.DORMITORY:
        window = await _dormitory_window(session, user, now, settings)
        if row.state == AffiliationState.CONFIRMED and row.expires_at == window[1]:
            return row
        row.expires_at = window[1]
    elif row.state == AffiliationState.CONFIRMED:
        return row
    row.confirmed_at = now
    row.confirmed_by = actor_id
    row.channel = channel
    await _record(
        session,
        row,
        AffiliationState.CONFIRMED,
        actor_id=actor_id,
        details={"document_type": document_type} if document_type is not None else None,
    )
    if window is not None:
        start, end = window
        payload = {
            "user_id": str(user.id),
            "claim_id": str(row.id),
            "expires_at": end.isoformat(),
        }
        await schedule_deadline(session, REMIND, start, payload)
        await schedule_deadline(session, EXPIRE, end, payload)
    return row


async def revoke_affiliation(
    session: AsyncSession,
    row: Affiliation,
    *,
    actor_id: UUID,
    channel: ConfirmationChannel,
    reason: str,
) -> AuditRecord:
    """Revoke a current proof while the caller holds the user's lock."""
    from campus.modules.notifications import notify  # noqa: PLC0415 - identity is imported there

    if row.effective_state() != AffiliationState.CONFIRMED:
        raise ProblemError(AFFILIATION_STATE_CONFLICT)
    decision = await _record(
        session,
        row,
        AffiliationState.REVOKED,
        actor_id=actor_id,
        reason=reason,
        details={"channel": channel},
    )
    row.revocation_audit_id = decision.id
    notify(
        session,
        {row.user_id},
        REVOCATION_NOTIFICATION,
        {
            "decision_id": str(decision.id),
            "kind": row.kind,
            "area_id": str(row.area_id),
        },
        AFFILIATION_REVOKED,
        event_id=decision.id,
    )
    return decision


async def restore_affiliation(
    session: AsyncSession, decision: AuditRecord, reviewer_id: UUID, settings: Settings
) -> None:
    """Restore the same claim only while this is still its active revocation."""
    if decision.object_id is None:
        raise ProblemError(AFFILIATION_CHANGED)
    user = await lock_affiliation_user(session, decision.participant_ids[0])
    row = await current_affiliation(session, user, decision.object_id)
    if row.channel is None:
        raise ProblemError(AFFILIATION_STATE_CONFLICT)
    await confirm_affiliation(
        session,
        user_id=user.id,
        claim_id=row.id,
        channel=ConfirmationChannel(row.channel),
        actor_id=reviewer_id,
        settings=settings,
        appeal_decision_id=decision.id,
    )


async def _due_claim(session: AsyncSession, job: JobInfo) -> Affiliation | None:
    user_id = UUID(job.payload["user_id"])
    user = await session.get(User, user_id, with_for_update=True)
    if user is None:
        return None
    row = await session.get(Affiliation, UUID(job.payload["claim_id"]))
    if (
        row is not None
        and row.user_id == user_id
        and row.state == AffiliationState.CONFIRMED
        and row.expires_at == datetime.fromisoformat(job.payload["expires_at"])
    ):
        return row
    return None


@deadline_handlers.register(REMIND)
async def remind_dormitory(session: AsyncSession, job: JobInfo) -> None:
    """Notify once, provided the proof still needs renewal."""
    from campus.modules.notifications import notify  # noqa: PLC0415 - identity is imported there

    row = await _due_claim(session, job)
    if (
        row is not None
        and row.effective_state() == AffiliationState.CONFIRMED
        and row.reminded_for != row.expires_at
    ):
        row.reminded_for = row.expires_at
        notify(
            session, {row.user_id}, REMINDER_TYPE, {}, RENEW_DORMITORY, event_id=job.id
        )


@deadline_handlers.register(EXPIRE)
async def expire_dormitory(session: AsyncSession, job: JobInfo) -> None:
    row = await _due_claim(session, job)
    if row is not None:
        await _record(session, row, AffiliationState.EXPIRED, actor_id=None)
