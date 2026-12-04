"""One appeal and one final review per eligible moderation decision."""

from datetime import datetime
from enum import StrEnum
from uuid import UUID

from sqlalchemy import (
    CheckConstraint,
    ForeignKey,
    Select,
    String,
    and_,
    cast,
    or_,
    select,
)
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import Mapped, aliased, mapped_column

from campus.core import clock
from campus.core.audit import REASON_MAX_LENGTH, AuditRecord, record_action
from campus.core.config import Settings
from campus.core.db import Entity
from campus.core.i18n import N_
from campus.core.web import ProblemError, ProblemType
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import (
    BLOCK_ACTION,
    FORBIDDEN,
    MANUAL_REVOCATION,
    restore_affiliation,
)
from campus.modules.moderation.disputes import DISPUTE_RESOLVE_ACTION, revise_dispute
from campus.modules.moderation.models import (
    ComplaintCase,
    ComplaintCaseStatus,
    Dispute,
    DisputeAction,
)
from campus.modules.moderation.sanctions import (
    CONTENT_HIDE_ACTION,
    CONTENT_REMOVE_ACTION,
    lift_block,
    restore_hidden_content,
)
from campus.modules.notifications import notify

APPEAL_EXISTS = ProblemType(
    "appeal_exists", 409, N_("This decision already has an appeal.")
)
APPEAL_DECIDED = ProblemType(
    "appeal_decided", 409, N_("This appeal already has a final decision.")
)
APPEAL_ACTION_INVALID = ProblemType(
    "appeal_action_invalid",
    422,
    N_("Choose a corrective dispute action only when upholding a dispute appeal."),
)
COMPLAINT_HIDE_ACTIONS = ("moderation.content.autohide", "moderation.content.hide")
COMPLAINT_DECISION_ACTION = "moderation.complaint.decide"
APPEAL_RESULT = N_("A reviewer decided your appeal.")


class AppealTarget(StrEnum):
    AFFILIATION_REVOCATION = "affiliation_revocation"
    ACCOUNT_BLOCK = "account_block"
    CONTENT_HIDE = "content_hide"
    DISPUTE_RESOLUTION = "dispute_resolution"


class AppealOutcome(StrEnum):
    UPHELD = "upheld"
    DISMISSED = "dismissed"


class Appeal(Entity):
    __tablename__ = "moderation_appeal"
    __table_args__ = (
        CheckConstraint(
            "(outcome IS NULL AND reviewer_id IS NULL AND decided_at IS NULL"
            " AND decision_reason IS NULL) OR"
            " (outcome IN ('upheld', 'dismissed') AND outcome IS NOT NULL"
            " AND reviewer_id IS NOT NULL AND decided_at IS NOT NULL"
            " AND decision_reason IS NOT NULL)",
            name="decision",
        ),
    )

    decision_id: Mapped[UUID] = mapped_column(unique=True)
    target: Mapped[str] = mapped_column(String(32))
    appellant_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), index=True
    )
    reason: Mapped[str] = mapped_column(String(REASON_MAX_LENGTH))
    outcome: Mapped[str | None] = mapped_column(String(9))
    reviewer_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("identity_user.id", ondelete="RESTRICT")
    )
    decided_at: Mapped[datetime | None] = mapped_column(index=True)
    decision_reason: Mapped[str | None] = mapped_column(String(REASON_MAX_LENGTH))
    dispute_action: Mapped[str | None] = mapped_column(String(20))


def source_target(action: str) -> AppealTarget:
    return {
        BLOCK_ACTION: AppealTarget.ACCOUNT_BLOCK,
        MANUAL_REVOCATION: AppealTarget.AFFILIATION_REVOCATION,
        DISPUTE_RESOLVE_ACTION: AppealTarget.DISPUTE_RESOLUTION,
    }.get(action, AppealTarget.CONTENT_HIDE)


def appeal_sources(appellant_id: UUID) -> Select[AuditRecord]:
    """Select eligible originals without including reporters or appeal decisions."""
    earlier_hide = aliased(AuditRecord)
    has_hidden_content = (
        select(earlier_hide.id)
        .where(
            earlier_hide.action.in_((*COMPLAINT_HIDE_ACTIONS, CONTENT_HIDE_ACTION)),
            earlier_hide.details["case_id"].as_string()
            == cast(ComplaintCase.id, String),
            earlier_hide.occurred_at <= AuditRecord.occurred_at,
        )
        .correlate(ComplaintCase, AuditRecord)
        .exists()
    )
    complaint_hide = (
        select(ComplaintCase.id)
        .where(
            ComplaintCase.author_id == appellant_id,
            or_(
                and_(
                    AuditRecord.action.in_(COMPLAINT_HIDE_ACTIONS),
                    cast(ComplaintCase.id, String)
                    == AuditRecord.details["case_id"].as_string(),
                ),
                and_(
                    AuditRecord.action == COMPLAINT_DECISION_ACTION,
                    AuditRecord.object_id == ComplaintCase.id,
                    AuditRecord.after["status"].as_string()
                    == ComplaintCaseStatus.UPHELD,
                    or_(
                        AuditRecord.before["hidden"].as_boolean().is_(True),
                        and_(
                            AuditRecord.before["hidden"].as_boolean().is_(None),
                            has_hidden_content,
                        ),
                    ),
                ),
            ),
        )
        .exists()
    )
    dispute_resolution = and_(
        AuditRecord.action == DISPUTE_RESOLVE_ACTION,
        AuditRecord.object_type == "dispute",
        select(Dispute.id).where(Dispute.id == AuditRecord.object_id).exists(),
    )
    return select(AuditRecord).where(
        AuditRecord.participant_ids.contains([appellant_id]),
        or_(
            AuditRecord.action.in_(
                (BLOCK_ACTION, CONTENT_HIDE_ACTION, CONTENT_REMOVE_ACTION)
            ),
            and_(
                AuditRecord.action == MANUAL_REVOCATION,
                AuditRecord.object_type == "affiliation",
                AuditRecord.details["channel"]
                .as_string()
                .in_(("headman", "administrator")),
            ),
            complaint_hide,
            dispute_resolution,
        ),
    )


async def appeal_source_decision(
    session: AsyncSession, decision_id: UUID, appellant_id: UUID
) -> AuditRecord:
    decision = await session.scalar(
        appeal_sources(appellant_id).where(AuditRecord.id == decision_id)
    )
    if decision is None:
        raise ProblemError(NOT_FOUND)
    return decision


async def file_appeal(
    session: AsyncSession, decision_id: UUID, appellant_id: UUID, reason: str
) -> Appeal:
    decision = await appeal_source_decision(session, decision_id, appellant_id)
    appeal: Appeal | None = await session.scalar(
        insert(Appeal)
        .values(
            decision_id=decision.id,
            target=source_target(decision.action),
            appellant_id=appellant_id,
            reason=reason,
        )
        .on_conflict_do_nothing(index_elements=[Appeal.decision_id])
        .returning(Appeal)
    )
    if appeal is None:
        raise ProblemError(APPEAL_EXISTS)
    return appeal


async def decide_appeal(  # noqa: PLR0913 - appeal, reviewer, decision and context
    session: AsyncSession,
    appeal_id: UUID,
    *,
    reviewer_id: UUID,
    outcome: AppealOutcome,
    reason: str,
    settings: Settings,
    dispute_action: DisputeAction | None = None,
) -> Appeal:
    appeal = await session.scalar(
        select(Appeal)
        .where(Appeal.id == appeal_id)
        .with_for_update()
        .execution_options(populate_existing=True)
    )
    if appeal is None:
        raise ProblemError(NOT_FOUND)
    decision = await appeal_source_decision(
        session, appeal.decision_id, appeal.appellant_id
    )
    if reviewer_id in (decision.actor_id, appeal.appellant_id):
        raise ProblemError(FORBIDDEN)
    if appeal.outcome is not None:
        raise ProblemError(APPEAL_DECIDED)
    requires_action = (
        appeal.target == AppealTarget.DISPUTE_RESOLUTION
        and outcome == AppealOutcome.UPHELD
    )
    if requires_action != (dispute_action is not None):
        raise ProblemError(APPEAL_ACTION_INVALID)
    if outcome == AppealOutcome.UPHELD:
        match appeal.target:
            case AppealTarget.ACCOUNT_BLOCK:
                await lift_block(session, decision.id)
            case AppealTarget.CONTENT_HIDE:
                await restore_hidden_content(session, decision, reviewer_id)
            case AppealTarget.AFFILIATION_REVOCATION:
                await restore_affiliation(session, decision, reviewer_id, settings)
            case AppealTarget.DISPUTE_RESOLUTION:
                if decision.object_id is None or dispute_action is None:
                    raise ProblemError(APPEAL_ACTION_INVALID)
                await revise_dispute(
                    session,
                    decision.object_id,
                    actor_id=reviewer_id,
                    action=dispute_action,
                    reason=reason,
                    settings=settings,
                )
    appeal.dispute_action = dispute_action
    appeal.outcome = outcome
    appeal.reviewer_id = reviewer_id
    appeal.decided_at = clock.now()
    appeal.decision_reason = reason
    audit = await record_action(
        session,
        actor_id=reviewer_id,
        action="moderation.appeal.decide",
        object_type="appeal",
        object_id=appeal.id,
        participant_ids=[appeal.appellant_id],
        after={
            "outcome": outcome,
            "decision_id": decision.id,
            "target": appeal.target,
            "dispute_action": dispute_action,
        },
        reason=reason,
    )
    notify(
        session,
        {appeal.appellant_id},
        "moderation.decided",
        {"appeal_id": str(appeal.id), "outcome": outcome},
        APPEAL_RESULT,
        event_id=audit.id,
    )
    return appeal
