"""Complaints, weighted hiding and the complaint decision (module 8, items 2-3).

A complaint names a target, a reason from the catalogue and an optional
comment. Every open complaint about one object belongs to its single open
:class:`ComplaintCase`, whose weight is the sum of the complainants'
weights at the moment of filing:

- the weight is ``scale * (a + prior_a) / (n + prior_n)`` bounded by
  ``[0, max]`` (``2 * (a + 1) / (n + 2)`` by default), where ``n`` is the
  number of reviewed complaints and ``a`` the confirmed ones; before any
  review it is the initial weight, and after the configured run of
  rejected complaints in a row it is 0 (appendix 4);
- once the sum reaches the threshold, the content is hidden until the
  decision and the case moves to the head of the queue;
- a headman's complaint about content published to their own dormitory or
  faculty hides it at once; outside the area it has the ordinary effect.

Repeat policy: one complaint per person per open case. A repeated
complaint while the case is open returns the first complaint with 200 and
adds no weight, hiding or notification; after the decision a new
complaint opens a new case. A target-scoped advisory lock serializes the
filings about one object, and a complainant-scoped one the rate limit, so
parallel complaints neither double the weight nor exceed the limit.

The decision confirms or rejects every open complaint of the case and
updates the complainants' standing that their future weight is computed
from. Dismissing a case restores the content it hid; upholding keeps it
hidden for the measures of #93.
"""

import math
from dataclasses import dataclass
from decimal import ROUND_HALF_UP, Decimal
from enum import StrEnum
from typing import Any
from uuid import UUID, uuid5

from sqlalchemy import func, select, text
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.audit import record_action
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.web import ProblemError, ProblemType
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import Role, RoleAssignment, User
from campus.modules.moderation.models import (
    WEIGHT_SCALE,
    Complaint,
    ComplaintCase,
    ComplaintCaseStatus,
    ComplaintReason,
    ComplaintStatus,
    ComplaintTargetType,
    HideSource,
    ReporterStanding,
)
from campus.modules.moderation.targets import TargetInfo, target_adapter
from campus.modules.notifications import CONTENT_HIDDEN, CONTENT_RESTORED, notify

COMPLAINT_REASON_INVALID = ProblemType(
    "complaint_reason_invalid",
    422,
    N_("Choose a complaint reason"),
    N_("Choose one of the active reasons of the community rules."),
)
COMPLAINT_OWN_CONTENT = ProblemType(
    "complaint_own_content",
    422,
    N_("You cannot complain about yourself"),
    N_("A complaint is filed about somebody else's content or profile."),
)
COMPLAINT_COMMENT_INVALID = ProblemType(
    "complaint_comment_invalid",
    422,
    N_("Invalid complaint comment"),
    N_("Shorten the comment to {max} characters."),
)
COMPLAINT_MESSAGES_INVALID = ProblemType(
    "complaint_messages_invalid",
    422,
    N_("Invalid attached messages"),
    N_(
        "Attach up to {max} messages of the same chat, and only to a"
        " complaint about a message."
    ),
)
COMPLAINT_RATE_LIMITED = ProblemType(
    "complaint_rate_limited", 429, N_("Too many complaints. Try again later.")
)
COMPLAINT_CASE_DECIDED = ProblemType(
    "complaint_case_decided",
    409,
    N_("The complaints are already decided"),
    N_("A decided case cannot be decided again."),
)
COMPLAINT_CASE_VERSION_CONFLICT = ProblemType(
    "complaint_case_version_conflict",
    409,
    N_("The case was changed by someone else"),
    N_("Reload the case. Its current version is {version}."),
)
COMPLAINT_DECISION_REASON_INVALID = ProblemType(
    "complaint_decision_reason_invalid",
    422,
    N_("Invalid decision reason"),
    N_("Describe the decision in 1 to {max} characters."),
)


class CaseDecision(StrEnum):
    """``uphold`` confirms the complaints; ``dismiss`` rejects them."""

    UPHOLD = "uphold"
    DISMISS = "dismiss"


class CaseVersionConflictError(ProblemError):
    """A moderator decided a case from a stale version."""

    def __init__(self, current_version: int) -> None:
        super().__init__(
            COMPLAINT_CASE_VERSION_CONFLICT, params={"version": current_version}
        )
        self.current_version = current_version


@dataclass(frozen=True, slots=True)
class FiledComplaint:
    """A complaint and whether this call filed it or returned the first one."""

    complaint: Complaint
    case: ComplaintCase
    created: bool


_QUANTUM = Decimal(1).scaleb(-WEIGHT_SCALE)


def reporter_weight(
    reviewed: int, confirmed: int, false_streak: int, settings: Settings
) -> Decimal:
    """The weight of a complainant with the given standing (appendix 4)."""
    if false_streak >= settings.complaint_false_streak:
        value = 0.0
    elif reviewed == 0:
        value = settings.complaint_initial_weight
    else:
        value = (
            settings.complaint_weight_scale
            * (confirmed + settings.complaint_weight_prior_confirmed)
            / (reviewed + settings.complaint_weight_prior_reviewed)
        )
    value = min(max(value, 0.0), settings.complaint_weight_max)
    return Decimal(repr(value)).quantize(_QUANTUM, rounding=ROUND_HALF_UP)


async def standing_weight(
    session: AsyncSession, user_id: UUID, settings: Settings
) -> Decimal:
    standing = await session.get(ReporterStanding, user_id)
    if standing is None:
        return reporter_weight(0, 0, 0, settings)
    return reporter_weight(
        standing.reviewed, standing.confirmed, standing.false_streak, settings
    )


async def _advisory_lock(session: AsyncSession, key: str) -> None:
    await session.execute(
        text("SELECT pg_advisory_xact_lock(hashtextextended(:key, 0))"), {"key": key}
    )


async def _retry_after(
    session: AsyncSession, reporter_id: UUID, settings: Settings
) -> int | None:
    """Seconds until the complainant may file again, or ``None``."""
    await _advisory_lock(session, f"complaint-reporter:{reporter_id}")
    now = clock.now()
    times = list(
        await session.scalars(
            select(Complaint.created_at)
            .where(
                Complaint.reporter_id == reporter_id,
                Complaint.created_at > now - settings.complaint_window,
            )
            .order_by(Complaint.created_at)
        )
    )
    limit = settings.complaint_limit
    if len(times) < limit:
        return None
    oldest = times[len(times) - limit]
    return max(1, math.ceil((oldest + settings.complaint_window - now).total_seconds()))


async def _active_reason(session: AsyncSession, reason_id: UUID) -> ComplaintReason:
    reason = await session.get(ComplaintReason, reason_id)
    if reason is None or not reason.active:
        raise ProblemError(COMPLAINT_REASON_INVALID)
    return reason


def _comment(comment: str | None, settings: Settings) -> str | None:
    normalized = (comment or "").strip()
    if len(normalized) > settings.complaint_comment_max_length:
        raise ProblemError(
            COMPLAINT_COMMENT_INVALID, max=settings.complaint_comment_max_length
        )
    return normalized or None


def _attached_ids(
    target_type: ComplaintTargetType,
    target_id: UUID,
    message_ids: list[UUID],
    settings: Settings,
) -> list[UUID]:
    """The messages to snapshot: the reported one first, without repeats."""
    if target_type != ComplaintTargetType.MESSAGE:
        if message_ids:
            raise ProblemError(
                COMPLAINT_MESSAGES_INVALID, max=settings.complaint_message_limit
            )
        return []
    ids = list(dict.fromkeys([target_id, *message_ids]))
    if len(ids) > settings.complaint_message_limit:
        raise ProblemError(
            COMPLAINT_MESSAGES_INVALID, max=settings.complaint_message_limit
        )
    return ids


async def _snapshot_messages(
    session: AsyncSession,
    complaint: Complaint,
    message_ids: list[UUID],
    settings: Settings,
) -> None:
    """Copy the attached messages of one chat into immutable snapshots.

    Only messages of the reported message's chat are accepted, and the
    complainant's membership of that chat was checked by the target; so
    the snapshot holds nothing the complainant could not read.
    """
    from campus.modules.chat import (  # noqa: PLC0415 - chat builds on listings
        ChatMessageHistory,
        snapshot_message,
    )

    rows = (
        await session.execute(
            select(ChatMessageHistory.id, ChatMessageHistory.chat_id).where(
                ChatMessageHistory.id.in_(message_ids)
            )
        )
    ).all()
    chats = {row.chat_id for row in rows}
    if len(chats) != 1 or {row.id for row in rows} != set(message_ids):
        raise ProblemError(
            COMPLAINT_MESSAGES_INVALID, max=settings.complaint_message_limit
        )
    for message_id in message_ids:
        await snapshot_message(
            session, complaint_id=complaint.id, message_id=message_id, settings=settings
        )
    complaint.message_ids = message_ids


async def _in_headman_area(
    session: AsyncSession, reporter_id: UUID, target: TargetInfo
) -> bool:
    if target.dormitory_id is None and target.faculty_id is None:
        return False
    query = select(RoleAssignment.id).where(
        RoleAssignment.user_id == reporter_id, RoleAssignment.role == Role.HEADMAN
    )
    if target.dormitory_id is not None:
        query = query.where(RoleAssignment.dormitory_id == target.dormitory_id)
    else:
        query = query.where(RoleAssignment.faculty_id == target.faculty_id)
    return await session.scalar(query.limit(1)) is not None


async def _open_case(
    session: AsyncSession, target_type: str, target_id: UUID
) -> ComplaintCase | None:
    return await session.scalar(
        select(ComplaintCase)
        .where(
            ComplaintCase.target_type == target_type,
            ComplaintCase.target_id == target_id,
            ComplaintCase.status == ComplaintCaseStatus.OPEN,
        )
        .with_for_update()
    )


async def _reason_codes(session: AsyncSession, case_id: UUID) -> list[str]:
    return sorted(
        set(
            await session.scalars(
                select(Complaint.reason_code).where(Complaint.case_id == case_id)
            )
        )
    )


def _case_params(case: ComplaintCase) -> dict[str, Any]:
    return {
        "case_id": str(case.id),
        "target_type": case.target_type,
        "target_id": str(case.target_id),
    }


async def _hide(
    session: AsyncSession,
    case: ComplaintCase,
    reporter_id: UUID,
    *,
    headman: bool,
) -> None:
    """Hide the content of the case once, notify the author and audit it."""
    codes = await _reason_codes(session, case.id)
    actor_id = reporter_id if headman else None
    adapter = target_adapter(case.target_type)
    if not await adapter.hide(session, case.target_id, actor_id, ", ".join(codes)):
        return
    source = HideSource.HEADMAN if headman else HideSource.WEIGHT
    case.hidden_at = clock.now()
    if not headman and case.auto_hidden_at is None:
        case.auto_hidden_at = case.hidden_at
    case.hide_source = source
    case.hidden_by_id = actor_id
    case.version += 1
    await session.flush()
    notify(
        session,
        {case.author_id},
        "moderation.hidden",
        {**_case_params(case), "hidden": True, "reasons": codes},
        message=CONTENT_HIDDEN,
        event_id=uuid5(case.id, "hidden"),
    )
    await record_action(
        session,
        actor_id=actor_id,
        action=(
            "moderation.content.hide" if headman else "moderation.content.autohide"
        ),
        object_type=case.target_type,
        object_id=case.target_id,
        participant_ids=[case.author_id, reporter_id] if headman else [case.author_id],
        after={"hidden": True, "source": source.value},
        details={
            "case_id": case.id,
            "weight": str(case.weight),
            "reason_codes": codes,
        },
    )


async def file_complaint(  # noqa: PLR0913, PLR0917 - the parts of a complaint
    session: AsyncSession,
    reporter_id: UUID,
    target_type: ComplaintTargetType,
    target_id: UUID,
    reason_id: UUID,
    comment: str | None,
    message_ids: list[UUID],
    settings: Settings,
) -> FiledComplaint:
    """File one complaint, or return the complainant's open one about it."""
    reporter = await session.get(User, reporter_id)
    if reporter is None:
        raise ProblemError(NOT_FOUND)
    adapter = target_adapter(target_type.value)
    target = await adapter.resolve(session, target_id, reporter, settings)
    if target.author_id == reporter_id:
        raise ProblemError(COMPLAINT_OWN_CONTENT)
    attached = _attached_ids(target_type, target_id, message_ids, settings)
    reason = await _active_reason(session, reason_id)
    normalized = _comment(comment, settings)

    await _advisory_lock(session, f"complaint-target:{target_type.value}:{target_id}")
    case = await _open_case(session, target_type.value, target_id)
    if case is not None:
        existing = await session.scalar(
            select(Complaint).where(
                Complaint.case_id == case.id, Complaint.reporter_id == reporter_id
            )
        )
        if existing is not None:
            return FiledComplaint(existing, case, created=False)
    retry = await _retry_after(session, reporter_id, settings)
    if retry is not None:
        raise ProblemError(COMPLAINT_RATE_LIMITED, headers={"Retry-After": str(retry)})

    weight = await standing_weight(session, reporter_id, settings)
    now = clock.now()
    if case is None:
        case = ComplaintCase(
            target_type=target_type.value,
            target_id=target_id,
            author_id=target.author_id,
            opened_at=now,
            weight=Decimal(0),
        )
        session.add(case)
        await session.flush()
    complaint = Complaint(
        case_id=case.id,
        reporter_id=reporter_id,
        reason_id=reason.id,
        reason_code=reason.code,
        reason_name_ru=reason.name_ru,
        reason_name_en=reason.name_en,
        rules_document_id=reason.rules_document_id,
        rules_clause=reason.rules_clause,
        comment=normalized,
        weight=weight,
        created_at=now,
        message_ids=[],
    )
    session.add(complaint)
    await session.flush()
    if attached:
        await _snapshot_messages(session, complaint, attached, settings)
    case.weight += weight
    # A new complaint changes what the moderator decides on.
    case.version += 1
    headman = await _in_headman_area(session, reporter_id, target)
    reached = case.weight >= Decimal(repr(settings.complaint_hide_threshold))
    if not case.priority and (headman or reached):
        case.priority = True
        case.prioritized_at = now
    if case.hidden_at is None and target.hideable and (headman or reached):
        await _hide(session, case, reporter_id, headman=headman)
    await session.flush()
    return FiledComplaint(complaint, case, created=True)


async def _lock_standings(
    session: AsyncSession, reporter_ids: list[UUID]
) -> dict[UUID, ReporterStanding]:
    """Create missing standings and lock all of them in a stable order."""
    if not reporter_ids:
        return {}
    now = clock.now()
    await session.execute(
        insert(ReporterStanding)
        .values([{"user_id": user_id, "updated_at": now} for user_id in reporter_ids])
        .on_conflict_do_nothing(index_elements=["user_id"])
    )
    rows = await session.scalars(
        select(ReporterStanding)
        .where(ReporterStanding.user_id.in_(reporter_ids))
        .order_by(ReporterStanding.user_id)
        .with_for_update()
        .execution_options(populate_existing=True)
    )
    return {row.user_id: row for row in rows}


def _normalize_reason(reason: str | None, settings: Settings) -> str:
    normalized = (reason or "").strip()
    if not normalized or len(normalized) > settings.dispute_reason_max_length:
        raise ProblemError(
            COMPLAINT_DECISION_REASON_INVALID, max=settings.dispute_reason_max_length
        )
    return normalized


async def decide_case(  # noqa: PLR0913, PLR0917 - the parts of a decision
    session: AsyncSession,
    case_id: UUID,
    moderator_id: UUID,
    decision: CaseDecision,
    reason: str,
    version: int,
    settings: Settings,
) -> ComplaintCase:
    """Confirm or reject every open complaint of one case, once.

    A stale version is a 409 with the current version; a decided case is a
    409 as well. The standing of every complainant, the restoration of the
    content, the notification and the audit record are written in the
    decision transaction.
    """
    justification = _normalize_reason(reason, settings)
    case = await session.scalar(
        select(ComplaintCase).where(ComplaintCase.id == case_id).with_for_update()
    )
    if case is None:
        raise ProblemError(NOT_FOUND)
    if case.version != version:
        raise CaseVersionConflictError(case.version)
    if case.status != ComplaintCaseStatus.OPEN:
        raise ProblemError(COMPLAINT_CASE_DECIDED)
    complaints = list(
        await session.scalars(
            select(Complaint)
            .where(
                Complaint.case_id == case.id,
                Complaint.status == ComplaintStatus.OPEN,
            )
            .order_by(Complaint.created_at, Complaint.id)
        )
    )
    reporters = sorted({complaint.reporter_id for complaint in complaints}, key=str)
    standings = await _lock_standings(session, reporters)
    upheld = decision == CaseDecision.UPHOLD
    now = clock.now()
    for complaint in complaints:
        complaint.status = (
            ComplaintStatus.CONFIRMED if upheld else ComplaintStatus.REJECTED
        )
        complaint.reviewed_at = now
    for reporter_id in reporters:
        standing = standings[reporter_id]
        standing.reviewed += 1
        if upheld:
            standing.confirmed += 1
            standing.false_streak = 0
        else:
            standing.false_streak += 1
        standing.updated_at = now
    restored = False
    if not upheld and case.hidden_at is not None:
        restored = await target_adapter(case.target_type).restore(
            session, case.target_id, moderator_id
        )
    case.status = (
        ComplaintCaseStatus.UPHELD.value if upheld else ComplaintCaseStatus.DISMISSED
    )
    case.decided_at = now
    case.decided_by_id = moderator_id
    case.decision_reason = justification
    case.version += 1
    await session.flush()
    if restored:
        notify(
            session,
            {case.author_id},
            "moderation.hidden",
            {**_case_params(case), "hidden": False},
            message=CONTENT_RESTORED,
            event_id=uuid5(case.id, "restored"),
        )
    await record_action(
        session,
        actor_id=moderator_id,
        action="moderation.complaint.decide",
        object_type="complaint_case",
        object_id=case.id,
        reason=justification,
        participant_ids=[case.author_id, *reporters],
        before={
            "status": ComplaintCaseStatus.OPEN.value,
            "version": version,
            "hidden": case.hidden_at is not None,
        },
        after={"status": case.status, "version": case.version, "restored": restored},
        details={
            "target_type": case.target_type,
            "target_id": case.target_id,
            "complaints": len(complaints),
        },
    )
    return case


async def complaint_count(session: AsyncSession, case_id: UUID) -> int:
    return int(
        await session.scalar(
            select(func.count())
            .select_from(Complaint)
            .where(Complaint.case_id == case_id)
        )
        or 0
    )
