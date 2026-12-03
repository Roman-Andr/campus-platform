"""One appeal per moderation decision, starting with affiliation revocations."""

from datetime import datetime
from enum import StrEnum
from uuid import UUID

from sqlalchemy import CheckConstraint, ForeignKey, String, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import Mapped, mapped_column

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
from campus.modules.moderation.sanctions import (
    CONTENT_HIDE_ACTION,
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
APPEAL_RESULT = N_("A reviewer decided your appeal.")


class AppealTarget(StrEnum):
    AFFILIATION_REVOCATION = "affiliation_revocation"
    ACCOUNT_BLOCK = "account_block"
    CONTENT_HIDE = "content_hide"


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
    decided_at: Mapped[datetime | None]
    decision_reason: Mapped[str | None] = mapped_column(String(REASON_MAX_LENGTH))


async def appeal_source_decision(
    session: AsyncSession, decision_id: UUID, appellant_id: UUID
) -> AuditRecord:
    decision = await session.get(AuditRecord, decision_id)
    if decision is None or decision.participant_ids != [appellant_id]:
        raise ProblemError(NOT_FOUND)
    if decision.action in (BLOCK_ACTION, CONTENT_HIDE_ACTION):
        return decision
    if (
        decision.object_type != "affiliation"
        or decision.action != MANUAL_REVOCATION
        or (decision.details or {}).get("channel") not in ("headman", "administrator")
    ):
        raise ProblemError(NOT_FOUND)
    return decision


async def file_appeal(
    session: AsyncSession, decision_id: UUID, appellant_id: UUID, reason: str
) -> Appeal:
    decision = await appeal_source_decision(session, decision_id, appellant_id)
    target = {
        BLOCK_ACTION: AppealTarget.ACCOUNT_BLOCK,
        CONTENT_HIDE_ACTION: AppealTarget.CONTENT_HIDE,
        MANUAL_REVOCATION: AppealTarget.AFFILIATION_REVOCATION,
    }[decision.action]
    appeal: Appeal | None = await session.scalar(
        insert(Appeal)
        .values(
            decision_id=decision.id,
            target=target,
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
) -> Appeal:
    appeal = await session.scalar(
        select(Appeal).where(Appeal.id == appeal_id).with_for_update()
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
    if outcome == AppealOutcome.UPHELD:
        match appeal.target:
            case AppealTarget.ACCOUNT_BLOCK:
                await lift_block(session, decision.id)
            case AppealTarget.CONTENT_HIDE:
                await restore_hidden_content(session, decision, reviewer_id)
            case AppealTarget.AFFILIATION_REVOCATION:
                await restore_affiliation(session, decision, reviewer_id, settings)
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
        after={"outcome": outcome, "decision_id": decision.id, "target": appeal.target},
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
