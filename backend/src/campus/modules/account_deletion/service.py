"""Account deletion eligibility and scheduled anonymization."""

from datetime import datetime
from uuid import UUID

import structlog
from sqlalchemy import ColumnElement, and_, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from campus.core import clock
from campus.core.anonymization import AccountAnonymized, dispatch_account_anonymized
from campus.core.config import Settings
from campus.core.i18n import N_, translate
from campus.core.mail import queue_email
from campus.core.student_status import student_exited
from campus.core.web import FieldError, ProblemError
from campus.modules.identity import (
    INACTIVE_ACCOUNT_TYPES,
    LAST_ADMINISTRATOR,
    User,
    erase_identity,
    lock_account_access,
    retain_registration_guard,
    revoke_user_roles,
)
from campus.modules.listings import (
    Interaction,
    InteractionStatus,
    Listing,
    LoanStage,
    PaymentClaim,
    PaymentClaimStatus,
    lock_deletion_listings,
    lock_listing_point_payers,
)
from campus.modules.moderation import Dispute, DisputeStatus
from campus.modules.points import close_account
from campus.modules.reputation import snapshot_no_shows

logger = structlog.get_logger(__name__)

DEFERRED_SUBJECT = N_("Account deletion postponed")
DEFERRED_BODY = N_(
    "Your account could not be deleted while there are outstanding obligations. "
    "Deletion will continue automatically once they have been resolved."
)


async def lock_deletion_obligations(
    session: AsyncSession, user_id: UUID
) -> tuple[list[Listing], list[FieldError]]:
    """Lock listing roots before checking deletion obligations."""
    listings = await lock_deletion_listings(session, user_id)
    party = or_(Listing.author_id == user_id, Interaction.participant_id == user_id)
    interaction = (
        select(Interaction.id, Listing.title)
        .join(Listing, Listing.id == Interaction.listing_id)
        .where(party)
    )
    loans = interaction.where(
        Listing.kind == "loan",
        or_(
            and_(
                Interaction.status == InteractionStatus.ACCEPTED,
                Interaction.stage == LoanStage.ISSUED,
            ),
            and_(
                Interaction.status == InteractionStatus.NO_SHOW,
                Interaction.return_due_at.is_not(None),
            ),
        ),
    )
    purchases = interaction.join(
        PaymentClaim, PaymentClaim.interaction_id == Interaction.id
    ).where(
        PaymentClaim.status.in_(
            (
                PaymentClaimStatus.CLAIMED,
                PaymentClaimStatus.DISPUTED,
                PaymentClaimStatus.CONFIRMED,
            )
        ),
        Interaction.status.not_in(
            (InteractionStatus.COMPLETED, InteractionStatus.CANCELLED)
        ),
    )
    disputes = (
        select(Dispute.id, Listing.title)
        .join(Listing, Listing.id == Dispute.listing_id)
        .outerjoin(Interaction, Interaction.id == Dispute.interaction_id)
        .where(
            Dispute.status == DisputeStatus.OPEN,
            or_(party, Dispute.opened_by_id == user_id),
        )
    )
    errors = []
    for code, query, key, path in (
        ("issued_loan", loans, Interaction.id, "interactions"),
        ("paid_purchase", purchases, Interaction.id, "interactions"),
        ("open_dispute", disputes, Dispute.id, "disputes"),
    ):
        for object_id, title in await session.execute(query.order_by(key)):
            errors.append(
                FieldError(code=code, detail=title, pointer=f"/{path}/{object_id}")
            )
    return listings, errors


def _due(now: datetime, settings: Settings) -> tuple[ColumnElement[bool], ...]:
    return (
        User.anonymized_at.is_(None),
        or_(User.deletion_retry_at.is_(None), User.deletion_retry_at <= now),
        or_(
            User.deletion_due_at <= now,
            and_(
                User.deletion_due_at.is_(None),
                User.account_type.in_(INACTIVE_ACCOUNT_TYPES),
                func.coalesce(User.last_sign_in_at, User.created_at)
                <= now - settings.inactive_account_retention,
            ),
        ),
    )


async def _anonymize_due(
    session: AsyncSession, user_id: UUID, settings: Settings
) -> bool:
    await lock_account_access(session, user_id, exclusive=True)
    now = clock.now()
    user = await session.scalar(
        select(User).where(User.id == user_id, *_due(now, settings)).with_for_update()
    )
    if user is None:
        return False

    listings, obligations = await lock_deletion_obligations(session, user.id)
    if not obligations:
        try:
            await revoke_user_roles(session, user_id=user.id, reason="account_deleted")
        except ProblemError as error:
            if error.problem_type != LAST_ADMINISTRATOR:
                raise
            obligations = [FieldError(code="last_administrator", detail="")]
    if obligations:
        if user.deletion_retry_at is None:
            queue_email(
                session,
                to=user.email,
                subject=translate(DEFERRED_SUBJECT, settings.default_locale),
                text=translate(DEFERRED_BODY, settings.default_locale),
            )
        user.deletion_retry_at = now + settings.account_deletion_retry
        return False

    if settings.registration_guard_secret is None:
        raise RuntimeError("CAMPUS_REGISTRATION_GUARD_SECRET is required")
    no_shows = await snapshot_no_shows(session, user.id)
    await lock_listing_point_payers(session, listings, account_id=user.id)
    await dispatch_account_anonymized(session, AccountAnonymized(user.id, settings))
    await close_account(session, user.id)
    anonymized_at = clock.now()
    await retain_registration_guard(session, user.id, settings, no_shows, anonymized_at)
    await erase_identity(session, user, anonymized_at=anonymized_at)
    await student_exited(session, user.id)
    return True


async def anonymize_due_accounts(
    sessions: async_sessionmaker[AsyncSession], settings: Settings
) -> int:
    """One transaction per account, with a fresh eligibility check under its lock."""
    async with sessions() as session:
        ids = list(
            await session.scalars(
                select(User.id)
                .where(*_due(clock.now(), settings))
                .order_by(
                    func.coalesce(
                        User.deletion_retry_at,
                        User.deletion_due_at,
                        User.last_sign_in_at,
                        User.created_at,
                    ),
                    User.id,
                )
                .limit(settings.account_deletion_batch)
            )
        )
    processed = 0
    for user_id in ids:
        try:
            async with sessions() as session, session.begin():
                anonymized = await _anonymize_due(session, user_id, settings)
            processed += anonymized
        except Exception as error:
            logger.error(
                "account_anonymization_failed",
                user_id=str(user_id),
                error=type(error).__name__,
                sqlstate=getattr(getattr(error, "orig", None), "sqlstate", None),
            )
    return processed
