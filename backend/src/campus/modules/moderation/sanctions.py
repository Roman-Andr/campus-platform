"""Explicit moderation measures and their transactional domain consequences."""

from datetime import datetime
from uuid import UUID, uuid4

from fastapi import Request
from sqlalchemy import func, or_, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.audit import AuditRecord, record_action
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.student_status import student_exited
from campus.core.web import ProblemError, ProblemType
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import (
    BLOCK_ACTION,
    AccountBlock,
    PermissionContext,
    Role,
    User,
    active_block,
    lock_account_access,
    revoke_user_sessions,
)
from campus.modules.listings import (
    Interaction,
    InteractionStatus,
    Listing,
    ListingStatus,
    ModerationObligation,
    WaitlistEntry,
    WaitlistStatus,
    apply_listing_sanction,
    lock_listing_point_payers,
)
from campus.modules.moderation.complaints import (
    _advisory_lock,
    _open_case,
)
from campus.modules.moderation.models import (
    ComplaintCase,
    ComplaintCaseStatus,
    ComplaintTargetType,
    HideSource,
    SanctionObligation,
)
from campus.modules.moderation.targets import target_adapter
from campus.modules.notifications import notify
from campus.modules.realtime import disconnect_user

CONTENT_HIDE_ACTION = "moderation.sanction.hide"
CONTENT_REMOVE_ACTION = "moderation.sanction.remove"
STAFF = (Role.MODERATOR, Role.ADMINISTRATOR)
BLOCKED_ALREADY = ProblemType(
    "account_already_blocked", 409, N_("The account already has an active block.")
)
INVALID_END = ProblemType(
    "account_block_end_invalid", 422, N_("The block must end in the future.")
)
HIDE_UNAVAILABLE = ProblemType(
    "moderation_hide_unavailable", 409, N_("This content cannot be hidden.")
)
ACCOUNT_BLOCK_NOTICE = N_("A moderator blocked your account.")


async def affected_listings(session: AsyncSession, user_id: UUID) -> list[Listing]:
    active_interaction = (
        select(Interaction.id)
        .where(
            Interaction.listing_id == Listing.id,
            Interaction.participant_id == user_id,
            or_(
                Interaction.status.in_(
                    (InteractionStatus.PENDING, InteractionStatus.ACCEPTED)
                ),
                (Interaction.status == InteractionStatus.NO_SHOW)
                & Interaction.return_due_at.is_not(None),
            ),
        )
        .exists()
    )
    active_waitlist = (
        select(WaitlistEntry.id)
        .where(
            WaitlistEntry.listing_id == Listing.id,
            WaitlistEntry.participant_id == user_id,
            WaitlistEntry.status.in_((WaitlistStatus.WAITING, WaitlistStatus.OFFERED)),
        )
        .exists()
    )
    return list(
        await session.scalars(
            select(Listing)
            .where(
                Listing.status != ListingStatus.DRAFT,
                or_(Listing.author_id == user_id, active_interaction, active_waitlist),
            )
            .order_by(Listing.id)
            .with_for_update(of=Listing)
        )
    )


def record_obligations(
    session: AsyncSession, decision_id: UUID, obligations: list[ModerationObligation]
) -> None:
    session.add_all(
        SanctionObligation(
            decision_id=decision_id,
            listing_id=item.listing_id,
            interaction_id=item.interaction_id,
            kind=item.kind,
        )
        for item in obligations
    )


async def block_account(  # noqa: PLR0913 - sanction context
    session: AsyncSession,
    request: Request,
    *,
    user_id: UUID,
    actor_id: UUID,
    reason: str,
    ends_at: datetime | None,
) -> AccountBlock:
    """Apply a block while the target's authenticated requests are fenced."""
    await lock_account_access(session, user_id, exclusive=True)
    # Sign-in and session replacement already serialize on this row.
    user = await session.scalar(
        select(User.id).where(User.id == user_id).with_for_update(key_share=True)
    )
    if user is None:
        raise ProblemError(NOT_FOUND)
    now = clock.now()
    if ends_at is not None and ends_at <= now:
        raise ProblemError(INVALID_END)
    if await active_block(session, user_id) is not None:
        raise ProblemError(BLOCKED_ALREADY)
    settings: Settings = request.app.state.settings
    block_id = uuid4()
    audit = await record_action(
        session,
        actor_id=actor_id,
        action=BLOCK_ACTION,
        object_type="account_block",
        object_id=block_id,
        participant_ids=[user_id],
        after={"ends_at": ends_at},
        reason=reason,
    )
    block = AccountBlock(
        id=block_id,
        created_at=now,
        user_id=user_id,
        actor_id=actor_id,
        decision_id=audit.id,
        reason=reason,
        ends_at=ends_at,
    )
    session.add(block)
    if ends_at is None:
        await student_exited(session, user_id)
    listings = await affected_listings(session, user_id)
    await lock_listing_point_payers(session, listings)
    for listing in listings:
        obligations = await apply_listing_sanction(
            session,
            listing,
            user_id=user_id,
            actor_id=actor_id,
            decision_id=audit.id,
            reason=reason,
            settings=settings,
        )
        record_obligations(session, audit.id, obligations)
    notify(
        session,
        {user_id},
        "moderation.decided",
        {"decision_id": str(audit.id)},
        ACCOUNT_BLOCK_NOTICE,
        event_id=audit.id,
    )
    await session.flush()
    # Disconnect before committing while the exclusive access lock fences
    # the connect proxy. Ordinary session events also retry the disconnect.
    await disconnect_user(settings, user_id)
    await revoke_user_sessions(request, session, user_id, block_id=block.id)
    return block


async def hide_content(  # noqa: PLR0913, PLR0917 - sanction context
    session: AsyncSession,
    settings: Settings,
    permissions: PermissionContext,
    target_type: ComplaintTargetType,
    target_id: UUID,
    reason: str,
    *,
    temporary: bool,
) -> AuditRecord:
    adapter = target_adapter(target_type.value)
    await _advisory_lock(session, f"complaint-target:{target_type.value}:{target_id}")
    case = await _open_case(session, target_type.value, target_id)
    target = await adapter.moderation_target(session, target_id)
    if temporary:
        permissions.require_scope(
            dormitory_id=target.dormitory_id, faculty_id=target.faculty_id
        )
    if not target.hideable:
        raise ProblemError(HIDE_UNAVAILABLE)
    if temporary:
        if not await adapter.hide(session, target_id, permissions.user_id, reason):
            raise ProblemError(HIDE_UNAVAILABLE)
        if case is None:
            case = ComplaintCase(
                target_type=target_type.value,
                target_id=target_id,
                author_id=target.author_id,
            )
            session.add(case)
        case.hidden_at = case.prioritized_at = clock.now()
        case.hidden_by_id = permissions.user_id
        case.hide_source = HideSource.HEADMAN
        case.priority = True
        case.version = (case.version or 0) + 1
        await session.flush()

    audit = await record_action(
        session,
        actor_id=permissions.user_id,
        action=CONTENT_HIDE_ACTION,
        object_type=target_type.value,
        object_id=target_id,
        participant_ids=[target.author_id],
        after={"hidden": True, "temporary": temporary},
        details={"case_id": case.id} if temporary and case is not None else None,
        reason=reason,
    )
    if not temporary:
        obligations = await adapter.sanction(
            session, target_id, target.author_id, permissions.user_id, audit, settings
        )
        record_obligations(session, audit.id, obligations)
    notify(
        session,
        {target.author_id},
        "moderation.hidden",
        {
            "decision_id": str(audit.id),
            "target_id": str(target_id),
            "target_type": target_type.value,
            "hidden": True,
            "reason": reason,
        },
        event_id=audit.id,
    )
    return audit


async def lift_block(session: AsyncSession, decision_id: UUID) -> None:
    root_id = await session.scalar(
        select(func.coalesce(AccountBlock.source_block_id, AccountBlock.id)).where(
            AccountBlock.decision_id == decision_id
        )
    )
    if root_id is None:
        return

    await session.scalar(
        select(AccountBlock.id).where(AccountBlock.id == root_id).with_for_update()
    )
    await session.execute(
        update(AccountBlock)
        .where(
            or_(AccountBlock.id == root_id, AccountBlock.source_block_id == root_id),
            AccountBlock.lifted_at.is_(None),
        )
        .values(lifted_at=clock.now())
    )


async def restore_hidden_content(
    session: AsyncSession, decision: AuditRecord, reviewer_id: UUID
) -> None:
    complaint_decision = decision.object_type == "complaint_case"
    case_id = (
        decision.object_id
        if complaint_decision
        else (decision.details or {}).get("case_id")
    )
    if case_id is None:
        adapter = target_adapter(decision.object_type)
        if decision.object_id is not None:
            await adapter.restore_sanction(
                session, decision.object_id, reviewer_id, decision.id
            )
        return
    case = await session.get(ComplaintCase, UUID(str(case_id)))
    if case is None:
        return
    await _advisory_lock(
        session, f"complaint-target:{case.target_type}:{case.target_id}"
    )
    case = await session.get(
        ComplaintCase, case.id, with_for_update=True, populate_existing=True
    )
    status = (
        ComplaintCaseStatus.UPHELD if complaint_decision else ComplaintCaseStatus.OPEN
    )
    if (
        case is None
        or case.status != status
        or case.hidden_at is None
        or case.hidden_at > decision.occurred_at
    ):
        return
    newer = await _open_case(session, case.target_type, case.target_id)
    if newer is not None and newer.id != case.id and newer.hidden_at is not None:
        return
    if not await target_adapter(case.target_type).restore(
        session, case.target_id, reviewer_id
    ):
        return
    case.hidden_at = None
    case.hide_source = None
    case.hidden_by_id = None
    case.version += 1
