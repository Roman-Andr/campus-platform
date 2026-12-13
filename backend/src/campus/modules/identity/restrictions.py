"""Account restrictions shared by HTTP authentication and realtime."""

from contextlib import suppress
from datetime import datetime
from typing import Any
from uuid import UUID

from fastapi import Request
from pydantic import BaseModel, ConfigDict
from sqlalchemy import (
    CheckConstraint,
    ColumnElement,
    ForeignKey,
    Index,
    SQLColumnExpression,
    String,
    and_,
    func,
    or_,
    select,
)
from sqlalchemy.engine import Row
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import Bundle, Mapped, mapped_column
from sqlalchemy.sql.expression import Exists

from campus.core import clock
from campus.core.audit import REASON_MAX_LENGTH
from campus.core.config import Settings
from campus.core.data_export import EXPORT_ROUTES
from campus.core.db import Entity
from campus.core.i18n import N_
from campus.core.web import (
    Instant,
    Page,
    PageParams,
    ProblemError,
    ProblemType,
    paginate,
)
from campus.core.web.auth import UNAUTHORIZED, Principal
from campus.modules.identity.models import Session, User

ACCOUNT_BLOCKED = ProblemType("account_blocked", 403, N_("Account blocked"), "{reason}")
BLOCK_ACTION = "moderation.account.block"
ALLOWED_WHILE_BLOCKED = frozenset(
    {
        "get_my_appeal",
        "list_my_appeal_sources",
        "get_my_appeal_source",
        "submit_appeal",
        *EXPORT_ROUTES,
        "get_my_account_deletion",
        "delete_my_account",
        "cancel_my_account_deletion",
        "sign_out",
    }
)

DELETION_MUTATIONS = frozenset({"delete_my_account", "cancel_my_account_deletion"})
DELETION_RESTRICTED_ROUTES = frozenset(
    {
        "publish_giveaway",
        "publish_loan",
        "publish_help_request",
        "publish_help_draft",
        "publish_exchange",
        "publish_skill",
        "publish_publication",
        "publish_listing",
        "publish_event",
        "publish_purchase",
        "reserve_giveaway",
        "cancel_my_listing_interaction",
        "confirm_assistant_action",
        "confirm_assistant_photo",
        "confirm_assistant_photo_draft",
        "confirm_assistant_help_photo_draft",
        "confirm_assistant_listing_edit",
        "select_assistant_meeting_option",
        "send_assistant_draft",
        "select_assistant_gallery_order",
        "confirm_assistant_gallery_edit",
        "offer_exchange",
        "propose_lesson",
        "repeat_lesson",
        "respond_to_help",
        "join_listing_waitlist",
        "accept_place_offer",
        "join_listing_purchase",
        "signup_event",
    }
)
ACCOUNT_DELETION_PENDING = ProblemType(
    "account_deletion_pending", 403, N_("Account deletion pending")
)


class AccountBlock(Entity):
    __tablename__ = "moderation_account_block"
    __table_args__ = (
        CheckConstraint("ends_at IS NULL OR ends_at > created_at", name="future_end"),
        CheckConstraint("char_length(btrim(reason)) > 0", name="reason_not_empty"),
        Index("ix_moderation_account_block_user", "user_id", "created_at"),
    )

    user_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    actor_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    decision_id: Mapped[UUID] = mapped_column(unique=True)
    reason: Mapped[str] = mapped_column(String(REASON_MAX_LENGTH))
    ends_at: Mapped[datetime | None]
    lifted_at: Mapped[datetime | None]
    source_block_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("moderation_account_block.id"), index=True
    )


class AccountBlockInfo(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    decision_id: UUID
    reason: str
    ends_at: Instant | None


def _block_is_active(at: datetime) -> ColumnElement[bool]:
    return and_(
        AccountBlock.lifted_at.is_(None),
        or_(AccountBlock.ends_at.is_(None), AccountBlock.ends_at > at),
    )


def active_account_block_exists(user_id: SQLColumnExpression[UUID]) -> Exists:
    return (
        select(AccountBlock.id)
        .where(AccountBlock.user_id == user_id, _block_is_active(clock.now()))
        .exists()
    )


class AdminUserBlock(BaseModel):
    decision_id: UUID
    created_at: Instant
    ends_at: Instant | None
    lifted_at: Instant | None
    active: bool


async def admin_user_blocks(
    session: AsyncSession, user_id: UUID, page: PageParams, settings: Settings
) -> Page[AdminUserBlock]:
    summary: Bundle[Row[object]] = Bundle(
        "block_summary",
        AccountBlock.decision_id,
        AccountBlock.created_at,
        AccountBlock.ends_at,
        AccountBlock.lifted_at,
        _block_is_active(clock.now()).label("active"),
    )
    query = (
        select(summary)
        .select_from(AccountBlock)
        .where(AccountBlock.user_id == user_id)
        .order_by(AccountBlock.created_at.desc(), AccountBlock.id.desc())
    )
    return await paginate(
        session,
        query,
        page,
        AdminUserBlock,
        settings=settings,
        context=f"admin-user-blocks:{user_id}",
    )


async def active_block(session: AsyncSession, user_id: UUID) -> AccountBlock | None:
    return await session.scalar(
        select(AccountBlock)
        .where(
            AccountBlock.user_id == user_id,
            _block_is_active(clock.now()),
        )
        .order_by(AccountBlock.created_at.desc(), AccountBlock.id.desc())
        .limit(1)
    )


async def lock_account_access(
    session: AsyncSession, user_id: UUID, *, exclusive: bool = False
) -> None:
    """Serialize account restrictions with requests without locking user FKs."""
    key = func.hashtextextended(f"account-access:{user_id}", 0)
    lock: Any = (
        func.pg_advisory_xact_lock(key)
        if exclusive
        else func.pg_advisory_xact_lock_shared(key)
    )
    await session.execute(select(lock))


async def live_session(session: AsyncSession, principal: Principal) -> bool:
    return (
        await session.scalar(
            select(Session.id).where(
                Session.id == principal.session_id,
                Session.user_id == principal.user_id,
                Session.revoked_at.is_(None),
            )
        )
        is not None
    )


async def check_account_access(
    request: Request, session: AsyncSession, principal: Principal
) -> bool:
    """Enforce the allowlist before consent and idempotency checks."""
    route_name = request.scope["route"].name
    target_id = None
    if route_name == "block_moderation_account":
        with suppress(ValueError):
            target_id = UUID(request.path_params["user_id"])
    account_ids = {principal.user_id}
    if target_id is not None:
        account_ids.add(target_id)
    for user_id in sorted(account_ids):
        await lock_account_access(
            session,
            user_id,
            exclusive=user_id == target_id or route_name in DELETION_MUTATIONS,
        )

    if not await live_session(session, principal):
        raise ProblemError(UNAUTHORIZED, headers={"WWW-Authenticate": "Bearer"})
    block = await active_block(session, principal.user_id)
    if block is None:
        if route_name in DELETION_RESTRICTED_ROUTES:
            due_at = await session.scalar(
                select(User.deletion_due_at).where(User.id == principal.user_id)
            )
            if due_at is not None:
                raise ProblemError(ACCOUNT_DELETION_PENDING, available_at=due_at)
        return False
    if route_name not in ALLOWED_WHILE_BLOCKED:
        raise ProblemError(
            ACCOUNT_BLOCKED, reason=block.reason, available_at=block.ends_at
        )
    return True
