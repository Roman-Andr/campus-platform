"""Retain only the data needed to prevent a fresh account from clearing sanctions."""

import hmac
from datetime import datetime
from typing import TypedDict
from uuid import UUID, uuid4

from sqlalchemy import ForeignKey, String, delete, func, select
from sqlalchemy.dialects.postgresql import JSONB, insert
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import Mapped, mapped_column

from campus.core import clock
from campus.core.audit import record_action
from campus.core.config import Settings
from campus.core.db import Base, Entity
from campus.modules.identity.models import UserEmail
from campus.modules.identity.restrictions import (
    BLOCK_ACTION,
    AccountBlock,
    active_block,
)


class NoShowSnapshot(TypedDict):
    at: str
    kind: str


class RegistrationGuard(Entity):
    __tablename__ = "identity_registration_guard"

    user_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("identity_user.id"), unique=True
    )
    block_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("moderation_account_block.id")
    )
    no_shows: Mapped[list[NoShowSnapshot]] = mapped_column(JSONB)


class RegistrationGuardAddress(Base):
    __tablename__ = "identity_registration_guard_address"

    address_hash: Mapped[str] = mapped_column(String(64), primary_key=True)
    guard_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_registration_guard.id", ondelete="CASCADE"), index=True
    )
    expires_at: Mapped[datetime] = mapped_column(index=True)


class InheritedNoShow(Entity):
    __tablename__ = "identity_inherited_no_show"

    user_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"), index=True)
    marked_at: Mapped[datetime]
    interaction_kind: Mapped[str] = mapped_column(String(32))


def _address_hash(settings: Settings, address: str) -> str:
    secret = settings.registration_guard_secret
    if secret is None:
        raise RuntimeError("CAMPUS_REGISTRATION_GUARD_SECRET is required")
    return hmac.digest(
        secret.get_secret_value().encode(), address.lower().encode(), "sha256"
    ).hex()


async def _lock(session: AsyncSession) -> None:
    # Both corporate addresses must claim the same record atomically. The
    # cleanup and anonymization paths also change the set of matching rows.
    await session.execute(
        select(
            func.pg_advisory_xact_lock(func.hashtextextended("registration-guard", 0))
        )
    )


async def retain_registration_guard(
    session: AsyncSession,
    user_id: UUID,
    settings: Settings,
    no_shows: list[NoShowSnapshot],
    anonymized_at: datetime,
) -> None:
    await _lock(session)
    addresses = list(
        await session.scalars(
            select(UserEmail.email).where(
                UserEmail.user_id == user_id, UserEmail.kind == "corporate"
            )
        )
    )
    guard = await session.scalar(
        select(RegistrationGuard).where(RegistrationGuard.user_id == user_id)
    )
    if not addresses and guard is None:
        return

    inherited = (
        await session.scalars(
            delete(InheritedNoShow)
            .where(InheritedNoShow.user_id == user_id)
            .returning(InheritedNoShow)
        )
    ).all()
    no_shows = [
        *no_shows,
        *(
            NoShowSnapshot(at=mark.marked_at.isoformat(), kind=mark.interaction_kind)
            for mark in inherited
        ),
    ]
    block = await active_block(session, user_id)
    if guard is None:
        guard = RegistrationGuard(no_shows=no_shows)
        session.add(guard)
    guard.user_id = None
    guard.block_id = block.id if block else None
    guard.no_shows = no_shows
    await session.flush()
    expires_at = anonymized_at + settings.registration_guard_retention
    for address in addresses:
        statement = insert(RegistrationGuardAddress).values(
            address_hash=_address_hash(settings, address),
            guard_id=guard.id,
            expires_at=expires_at,
        )
        await session.execute(
            statement.on_conflict_do_update(
                index_elements=["address_hash"],
                set_={"guard_id": guard.id, "expires_at": expires_at},
            )
        )


async def find_registration_guard(
    session: AsyncSession, address: str, settings: Settings
) -> RegistrationGuard | None:
    digest = _address_hash(settings, address)
    await _lock(session)
    return await session.scalar(
        select(RegistrationGuard)
        .join(RegistrationGuardAddress)
        .where(
            RegistrationGuardAddress.address_hash == digest,
            RegistrationGuardAddress.expires_at > clock.now(),
        )
    )


async def claim_registration_guard(
    session: AsyncSession, guard: RegistrationGuard | None, user_id: UUID
) -> None:
    if guard is None:
        return

    guard.user_id = user_id
    session.add_all(
        InheritedNoShow(
            user_id=user_id,
            marked_at=datetime.fromisoformat(mark["at"]),
            interaction_kind=mark["kind"],
        )
        for mark in guard.no_shows
    )
    if guard.block_id is None:
        return
    block = (
        await session.scalars(
            select(AccountBlock).where(AccountBlock.id == guard.block_id)
        )
    ).one()
    root_id = block.source_block_id or block.id
    # Appeals also lock the root before lifting any copy of the sanction.
    root = (
        await session.scalars(
            select(AccountBlock)
            .where(AccountBlock.id == root_id)
            .with_for_update()
            .execution_options(populate_existing=True)
        )
    ).one()
    now = clock.now()
    if root.lifted_at is not None or (root.ends_at is not None and root.ends_at <= now):
        return

    block_id = uuid4()
    audit = await record_action(
        session,
        actor_id=root.actor_id,
        action=BLOCK_ACTION,
        object_type="account_block",
        object_id=block_id,
        reason=root.reason,
        participant_ids=[user_id],
        after={"ends_at": root.ends_at},
        details={"restored": True},
    )
    session.add(
        AccountBlock(
            id=block_id,
            created_at=now,
            user_id=user_id,
            actor_id=root.actor_id,
            decision_id=audit.id,
            reason=root.reason,
            ends_at=root.ends_at,
            source_block_id=root.id,
        )
    )


async def purge_registration_guards(session: AsyncSession) -> None:
    await _lock(session)
    await session.execute(
        delete(RegistrationGuardAddress).where(
            RegistrationGuardAddress.expires_at <= clock.now()
        )
    )
    await session.execute(
        delete(RegistrationGuard).where(
            ~select(RegistrationGuardAddress.guard_id)
            .where(RegistrationGuardAddress.guard_id == RegistrationGuard.id)
            .exists()
        )
    )
