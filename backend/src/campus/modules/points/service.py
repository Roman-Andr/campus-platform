"""Update the cached account and journal together in the caller's transaction."""

from collections.abc import Collection
from datetime import datetime, timedelta
from uuid import UUID
from zoneinfo import ZoneInfo

from sqlalchemy import and_, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Settings, get_settings
from campus.core.i18n import N_
from campus.core.web import ProblemError, ProblemType
from campus.modules.points.models import OperationKind, PointAccount, PointOperation

INSUFFICIENT_POINTS = ProblemType(
    "insufficient_points",
    409,
    N_("Insufficient points"),
    N_("The reservation would bring the available balance below its minimum."),
)


def _post(  # noqa: PLR0913 - ledger deltas and their interaction
    session: AsyncSession,
    account: PointAccount,
    kind: OperationKind,
    *,
    balance_delta: int = 0,
    reserved_delta: int = 0,
    interaction_id: UUID | None = None,
    occurred_at: datetime | None = None,
) -> None:
    account.balance_units += balance_delta
    account.reserved_units += reserved_delta
    account.version += 1
    session.add(
        PointOperation(
            user_id=account.user_id,
            kind=kind,
            balance_delta=balance_delta,
            reserved_delta=reserved_delta,
            interaction_id=interaction_id,
            created_at=occurred_at or clock.now(),
        )
    )


async def open_account(
    session: AsyncSession, user_id: UUID, settings: Settings
) -> None:
    account = PointAccount(
        user_id=user_id, balance_units=0, reserved_units=0, version=0
    )
    session.add(account)
    await session.flush()
    _post(
        session, account, OperationKind.START, balance_delta=settings.points_start_units
    )
    await session.flush()


async def lock_accounts(
    session: AsyncSession, user_ids: Collection[UUID]
) -> dict[UUID, PointAccount]:
    if not user_ids:
        return {}
    accounts = await session.scalars(
        select(PointAccount)
        .where(PointAccount.user_id.in_(user_ids))
        .order_by(PointAccount.user_id)
        .with_for_update()
        .execution_options(populate_existing=True)
    )
    return {account.user_id: account for account in accounts}


async def reserve_points(
    session: AsyncSession,
    interaction_id: UUID,
    payer_id: UUID,
    units: int,
    settings: Settings,
) -> None:
    payer = (await lock_accounts(session, {payer_id}))[payer_id]
    if (
        payer.balance_units - payer.reserved_units - units
        < settings.points_min_available_units
    ):
        raise ProblemError(INSUFFICIENT_POINTS)
    _post(
        session,
        payer,
        OperationKind.RESERVE,
        reserved_delta=units,
        interaction_id=interaction_id,
    )


async def _no_meeting_allowance(  # noqa: PLR0913 - monthly limit context
    session: AsyncSession,
    payer: UUID,
    recipient: UUID,
    now: datetime,
    *,
    timezone: str,
    settings: Settings,
) -> int:
    from campus.modules.listings import (  # noqa: PLC0415
        CompletionMethod,
        Interaction,
        Listing,
    )

    start = now.astimezone(ZoneInfo(timezone)).replace(
        day=1, hour=0, minute=0, second=0, microsecond=0, fold=0
    )
    end = (start + timedelta(days=32)).replace(day=1)
    same_pair = or_(
        and_(Listing.author_id == payer, Interaction.participant_id == recipient),
        and_(Listing.author_id == recipient, Interaction.participant_id == payer),
    )
    pair_used, recipient_used = (
        await session.execute(
            select(
                func.coalesce(
                    func.sum(PointOperation.balance_delta).filter(same_pair), 0
                ),
                func.coalesce(
                    func.sum(PointOperation.balance_delta).filter(
                        PointOperation.user_id == recipient
                    ),
                    0,
                ),
            )
            .join(Interaction, Interaction.id == PointOperation.interaction_id)
            .join(Listing, Listing.id == Interaction.listing_id)
            .where(
                PointOperation.kind == OperationKind.TRANSFER,
                PointOperation.balance_delta > 0,
                PointOperation.user_id.in_((payer, recipient)),
                PointOperation.created_at >= start,
                PointOperation.created_at < end,
                Interaction.completion_method == CompletionMethod.NO_MEETING,
            )
        )
    ).one()
    return max(
        0,
        min(
            settings.points_no_meeting_pair_units - int(pair_used),
            settings.points_no_meeting_recipient_units - int(recipient_used),
        ),
    )


async def settle_points(
    session: AsyncSession,
    interaction_id: UUID,
    *,
    participants: tuple[UUID, UUID] | None = None,
    no_meeting_timezone: str | None = None,
    settings: Settings | None = None,
) -> tuple[int, int] | None:
    """Settle a hold under account locks and return requested and credited units."""
    hold = await session.scalar(
        select(PointOperation).where(
            PointOperation.interaction_id == interaction_id,
            PointOperation.kind == OperationKind.RESERVE,
        )
    )
    if hold is None:
        return None
    accounts = await lock_accounts(session, participants or (hold.user_id,))
    payer = accounts[hold.user_id]
    now = clock.now()
    reserved = hold.reserved_delta
    units = 0
    if participants is not None:
        recipient = next(
            account for account in accounts.values() if account is not payer
        )
        units = reserved
        if no_meeting_timezone is not None:
            units = min(
                reserved,
                await _no_meeting_allowance(
                    session,
                    payer.user_id,
                    recipient.user_id,
                    now,
                    timezone=no_meeting_timezone,
                    settings=settings or get_settings(),
                ),
            )
        if units:
            _post(
                session,
                recipient,
                OperationKind.TRANSFER,
                balance_delta=units,
                interaction_id=interaction_id,
                occurred_at=now,
            )
    _post(
        session,
        payer,
        OperationKind.TRANSFER if units else OperationKind.RELEASE,
        balance_delta=-units,
        reserved_delta=-reserved,
        interaction_id=interaction_id,
        occurred_at=now,
    )
    return reserved, units


async def credited_transfer(
    session: AsyncSession, interaction_id: UUID
) -> PointOperation | None:
    return await session.scalar(
        select(PointOperation).where(
            PointOperation.interaction_id == interaction_id,
            PointOperation.kind == OperationKind.TRANSFER,
            PointOperation.balance_delta > 0,
        )
    )


async def compensate_transfer(
    session: AsyncSession,
    transfer: PointOperation,
    payer_id: UUID,
    requested: int,
    settings: Settings,
) -> tuple[int, str | None]:
    """Refund the payer within the recipient's available-balance floor."""
    accounts = await lock_accounts(session, {payer_id, transfer.user_id})
    closed = await session.scalar(
        select(PointOperation.id)
        .where(
            PointOperation.user_id.in_(accounts),
            PointOperation.kind == OperationKind.DELETE,
        )
        .limit(1)
    )
    if closed is not None:
        return 0, "points_account_closed"
    payer, recipient = accounts[payer_id], accounts[transfer.user_id]
    capacity = recipient.balance_units - recipient.reserved_units
    units = min(requested, max(0, capacity - settings.points_min_available_units))
    if units:
        for account, delta in ((payer, units), (recipient, -units)):
            _post(
                session,
                account,
                OperationKind.COMPENSATION,
                balance_delta=delta,
                interaction_id=transfer.interaction_id,
            )
    return units, "points_balance_floor" if units < requested else None


async def close_account(session: AsyncSession, user_id: UUID) -> None:
    account = (await lock_accounts(session, {user_id})).get(user_id)
    if account is None:
        return
    if account.reserved_units:
        raise RuntimeError("Points are still reserved for the closing account.")
    _post(session, account, OperationKind.DELETE, balance_delta=-account.balance_units)
