"""Update the cached account and journal together in the caller's transaction."""

from collections.abc import Collection
from uuid import UUID

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Settings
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


async def settle_points(
    session: AsyncSession,
    interaction_id: UUID,
    *,
    participants: tuple[UUID, UUID] | None = None,
) -> None:
    """Apply an accepted interaction's hold. A missing recipient means release."""
    hold = await session.scalar(
        select(PointOperation).where(
            PointOperation.interaction_id == interaction_id,
            PointOperation.kind == OperationKind.RESERVE,
        )
    )
    if hold is None:
        return
    units = hold.reserved_delta
    if participants is None:
        payer = (await lock_accounts(session, {hold.user_id}))[hold.user_id]
        _post(
            session,
            payer,
            OperationKind.RELEASE,
            reserved_delta=-units,
            interaction_id=interaction_id,
        )
        return
    accounts = await lock_accounts(session, participants)
    for user_id, account in accounts.items():
        is_payer = user_id == hold.user_id
        _post(
            session,
            account,
            OperationKind.TRANSFER,
            balance_delta=-units if is_payer else units,
            reserved_delta=-units if is_payer else 0,
            interaction_id=interaction_id,
        )


async def close_account(session: AsyncSession, user_id: UUID) -> None:
    account = (await lock_accounts(session, {user_id})).get(user_id)
    if account is None:
        return
    if account.reserved_units:
        raise RuntimeError("Points are still reserved for the closing account.")
    _post(session, account, OperationKind.DELETE, balance_delta=-account.balance_units)
