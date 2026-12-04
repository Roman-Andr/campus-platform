"""Validate Telegram Mini App launches and manage their account links."""

import hashlib
import hmac
import json
from dataclasses import dataclass
from datetime import UTC, datetime
from urllib.parse import parse_qsl
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import delete, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.audit import record_action
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.web import ProblemError, ProblemType
from campus.modules.identity.models import TelegramLaunchUse, TelegramLink, User

TELEGRAM_DISABLED = ProblemType(
    "telegram_sign_in_disabled", 503, N_("Telegram sign-in is unavailable")
)
TELEGRAM_INVALID = ProblemType(
    "telegram_launch_invalid", 401, N_("Invalid Telegram launch data")
)
TELEGRAM_EXPIRED = ProblemType(
    "telegram_launch_expired", 401, N_("Telegram launch data expired")
)
TELEGRAM_REPLAYED = ProblemType(
    "telegram_launch_replayed", 409, N_("Telegram launch data already used")
)
TELEGRAM_UNLINKED = ProblemType(
    "telegram_account_unlinked", 404, N_("Telegram account is not linked")
)
TELEGRAM_LINK_CONFLICT = ProblemType(
    "telegram_link_conflict", 409, N_("A Telegram account link already exists")
)
MAX_INIT_DATA_LENGTH = 8192
# Telegram user identifiers have at most 52 significant bits.
MAX_TELEGRAM_USER_ID = (1 << 52) - 1


class TelegramLaunchInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    init_data: str = Field(min_length=1, max_length=MAX_INIT_DATA_LENGTH)


class TelegramLinkStatus(BaseModel):
    enabled: bool
    linked: bool


@dataclass(frozen=True)
class TelegramLaunch:
    telegram_user_id: int
    signature_hash: bytes
    expires_at: datetime


def telegram_enabled(settings: Settings) -> bool:
    return bool(
        settings.telegram_bot_token and settings.telegram_bot_token.get_secret_value()
    )


def validate_telegram_launch(raw: str, settings: Settings) -> TelegramLaunch:
    """Verify the WebAppData HMAC before interpreting Telegram's user fields."""
    token = settings.telegram_bot_token
    if token is None or not token.get_secret_value():
        raise ProblemError(TELEGRAM_DISABLED)
    try:
        pairs = parse_qsl(raw, strict_parsing=True, errors="strict")
        fields = dict(pairs)
        if len(fields) != len(pairs) or any(
            not key.isascii()
            or not key.replace("_", "").isalnum()
            or "\n" in value
            or "\r" in value
            for key, value in pairs
        ):
            raise ValueError
        signature = fields.pop("hash")
        data_check = "\n".join(
            f"{key}={value}" for key, value in sorted(fields.items())
        )
        key = hmac.digest(b"WebAppData", token.get_secret_value().encode(), "sha256")
        expected = hmac.digest(key, data_check.encode(), "sha256")
        if not signature.isascii() or not hmac.compare_digest(
            expected.hex(), signature
        ):
            raise ValueError
        now = clock.now()
        issued_at = datetime.fromtimestamp(int(fields["auth_date"]), tz=UTC)
        expires_at = issued_at + settings.telegram_init_data_max_age
        user = json.loads(fields["user"])
        user_id = user.get("id") if isinstance(user, dict) else None
        if type(user_id) is not int or not 1 <= user_id <= MAX_TELEGRAM_USER_ID:
            raise ValueError
    except ValueError, KeyError, OverflowError, OSError:
        raise ProblemError(TELEGRAM_INVALID) from None
    if not issued_at <= now < expires_at:
        raise ProblemError(TELEGRAM_EXPIRED)
    return TelegramLaunch(user_id, hashlib.sha256(expected).digest(), expires_at)


async def consume_telegram_launch(
    session: AsyncSession, launch: TelegramLaunch
) -> None:
    claimed = await session.scalar(
        insert(TelegramLaunchUse)
        .values(signature_hash=launch.signature_hash, expires_at=launch.expires_at)
        .on_conflict_do_nothing()
        .returning(TelegramLaunchUse.signature_hash)
    )
    if launch.expires_at <= clock.now():
        raise ProblemError(TELEGRAM_EXPIRED)
    if claimed is None:
        raise ProblemError(TELEGRAM_REPLAYED)


async def lock_linked_telegram_user(
    session: AsyncSession, launch: TelegramLaunch
) -> User:
    user = await session.scalar(
        select(User)
        .join(TelegramLink, TelegramLink.user_id == User.id)
        .where(
            TelegramLink.telegram_user_id == launch.telegram_user_id,
            User.anonymized_at.is_(None),
        )
        .with_for_update(of=User)
    )
    # The join can see a link that was deleted while waiting for the account.
    if user is not None:
        link = await session.get(TelegramLink, user.id)
        if (
            link is not None
            and link.mini_app_linked
            and link.telegram_user_id == launch.telegram_user_id
        ):
            return user
    raise ProblemError(TELEGRAM_UNLINKED)


async def link_telegram(
    session: AsyncSession, user_id: UUID, launch: TelegramLaunch
) -> None:
    await consume_telegram_launch(session, launch)
    linked = await session.scalar(
        insert(TelegramLink)
        .values(user_id=user_id, telegram_user_id=launch.telegram_user_id)
        .on_conflict_do_nothing()
        .returning(TelegramLink.user_id)
    )
    if linked is None:
        # Only a bot link for this same account and Telegram identity can
        # gain Mini App sign-in. A collision on either unique key stays a 409.
        linked = await session.scalar(
            update(TelegramLink)
            .where(
                TelegramLink.user_id == user_id,
                TelegramLink.telegram_user_id == launch.telegram_user_id,
                TelegramLink.mini_app_linked.is_(False),
            )
            .values(mini_app_linked=True)
            .returning(TelegramLink.user_id)
        )
    if linked is None:
        raise ProblemError(TELEGRAM_LINK_CONFLICT)
    await _audit_link(session, user_id, linked=True)


async def unlink_telegram(session: AsyncSession, user_id: UUID) -> None:
    link = await session.get(TelegramLink, user_id)
    if link is None or not link.mini_app_linked:
        return
    if link.bot_chat_id is None:
        await session.execute(
            delete(TelegramLink).where(TelegramLink.user_id == user_id)
        )
    else:
        await session.execute(
            update(TelegramLink)
            .where(TelegramLink.user_id == user_id)
            .values(mini_app_linked=False)
        )
    await _audit_link(session, user_id, linked=False)


async def _audit_link(session: AsyncSession, user_id: UUID, *, linked: bool) -> None:
    await record_action(
        session,
        actor_id=user_id,
        action="identity.telegram.link" if linked else "identity.telegram.unlink",
        object_type="user",
        object_id=user_id,
        before={"linked": not linked},
        after={"linked": linked},
    )
