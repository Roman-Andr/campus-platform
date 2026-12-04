"""Proof of private-chat ownership and the shared Telegram account binding."""

import secrets
from hashlib import sha256
from typing import cast
from uuid import UUID

from pydantic import BaseModel, Field
from sqlalchemy import delete, or_, select, text
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.audit import record_action
from campus.core.config import Locale, Settings
from campus.core.i18n import N_
from campus.core.web import ProblemError, ProblemType
from campus.modules.identity.consents import cross_border_allowed, lock_consent_state
from campus.modules.identity.models import TelegramBotChallenge, TelegramLink, User
from campus.modules.identity.telegram import MAX_TELEGRAM_USER_ID, telegram_enabled

BOT_DISABLED = ProblemType(
    "telegram_bot_disabled", 503, N_("Telegram notifications are unavailable")
)
BOT_CONSENT_REQUIRED = ProblemType(
    "telegram_bot_consent_required",
    403,
    N_("Allow cross-border transfer before connecting Telegram notifications"),
)
BOT_LINK_INVALID = ProblemType(
    "telegram_bot_link_invalid",
    409,
    N_("The Telegram connection code is invalid or expired"),
)
BOT_CONNECTED = ProblemType(
    "telegram_bot_connected", 409, N_("Telegram notifications are already connected")
)
LINK_REJECTED = N_("This Campus link is invalid, expired, or already used.")
LINK_CONNECTED = N_("Campus notifications are connected.")
LINK_CONFIRMATION = N_("Enter this code in your Campus profile to connect: {code}")
LINK_STOPPED = N_("Campus notifications are disconnected.")

START_PAYLOAD_LIMIT = 64


class TelegramBotStatus(BaseModel):
    enabled: bool
    linked: bool
    consent_allowed: bool
    confirmation_pending: bool


class TelegramBotLinkUrl(BaseModel):
    url: str


class TelegramBotConfirmation(BaseModel):
    code: str = Field(min_length=1, max_length=START_PAYLOAD_LIMIT)


class TelegramPeer(BaseModel):
    id: int = Field(strict=True, ge=1, le=MAX_TELEGRAM_USER_ID)
    language_code: str | None = None


class TelegramChat(BaseModel):
    id: int
    type: str


class TelegramMessage(BaseModel):
    chat: TelegramChat
    sender: TelegramPeer | None = Field(default=None, validation_alias="from")
    text: str = ""


class TelegramUpdate(BaseModel):
    update_id: int
    message: TelegramMessage | None = None


def bot_enabled(settings: Settings) -> bool:
    return bool(
        telegram_enabled(settings)
        and settings.telegram_bot_username
        and settings.telegram_web_app_url
        and settings.redis_url
        and (
            settings.telegram_bot_mode == "polling" or settings.telegram_webhook_secret
        )
    )


def _digest(secret: str) -> bytes:
    return sha256(secret.encode()).digest()


async def lock_bot_user(session: AsyncSession, user_id: UUID) -> bool:
    """Use the consent lock first, then the account row shared with Mini App."""
    await lock_consent_state(session, user_id)
    user = await session.get(
        User, user_id, with_for_update=True, populate_existing=True
    )
    return bool(user and not user.anonymized_at and not user.deletion_due_at)


async def issue_link(
    session: AsyncSession, user_id: UUID, settings: Settings
) -> TelegramBotLinkUrl:
    if not bot_enabled(settings):
        raise ProblemError(BOT_DISABLED)
    if not await lock_bot_user(session, user_id) or not await cross_border_allowed(
        session, user_id
    ):
        raise ProblemError(BOT_CONSENT_REQUIRED)
    link = await session.get(TelegramLink, user_id)
    if link is not None and link.bot_chat_id is not None:
        raise ProblemError(BOT_CONNECTED)
    token = secrets.token_urlsafe(settings.telegram_bot_link_token_bytes)
    values = {
        "token_hash": _digest(token),
        "expires_at": clock.now() + settings.telegram_bot_link_ttl,
        "confirmation_hash": None,
        "telegram_user_id": None,
        "chat_id": None,
        "locale": None,
    }
    await session.execute(
        insert(TelegramBotChallenge)
        .values(user_id=user_id, **values)
        .on_conflict_do_update(
            index_elements=[TelegramBotChallenge.user_id], set_=values
        )
    )
    return TelegramBotLinkUrl(
        url=f"https://t.me/{settings.telegram_bot_username}?start={token}",
    )


async def _audit(session: AsyncSession, user_id: UUID, *, linked: bool) -> None:
    action = "identity.telegram_bot.link" if linked else "identity.telegram_bot.unlink"
    await record_action(
        session,
        actor_id=user_id,
        action=action,
        object_type="user",
        object_id=user_id,
        before={"linked": not linked},
        after={"linked": linked},
    )


async def _connect(
    session: AsyncSession,
    user_id: UUID,
    telegram_user_id: int,
    chat_id: int,
    locale: Locale,
) -> bool:
    values = {
        "bot_chat_id": chat_id,
        "bot_linked_at": clock.now(),
        "bot_locale": locale,
    }
    # A conflicting chat/identity owned by another account returns no row.
    # Serialize the existing-row update with insertions on the same chat
    # through the private-chat lock acquired by callers.
    link = await session.get(TelegramLink, user_id)
    if link is not None:
        if link.telegram_user_id != telegram_user_id or link.bot_chat_id is not None:
            return False
        other_chat = await session.scalar(
            select(TelegramLink.user_id).where(TelegramLink.bot_chat_id == chat_id)
        )
        if other_chat is not None:
            return False
        link.bot_chat_id = chat_id
        link.bot_linked_at = clock.now()
        link.bot_locale = locale
    elif (
        await session.scalar(
            insert(TelegramLink)
            .values(
                user_id=user_id,
                telegram_user_id=telegram_user_id,
                mini_app_linked=False,
                **values,
            )
            .on_conflict_do_nothing()
            .returning(TelegramLink.user_id)
        )
        is None
    ):
        return False
    await _audit(session, user_id, linked=True)
    return True


async def disconnect_bot(session: AsyncSession, user_id: UUID) -> None:
    await session.execute(
        delete(TelegramBotChallenge).where(TelegramBotChallenge.user_id == user_id)
    )
    link = await session.get(TelegramLink, user_id, populate_existing=True)
    if link is None or link.bot_chat_id is None:
        return
    if link.mini_app_linked:
        link.bot_chat_id = None
        link.bot_linked_at = None
        link.bot_locale = None
    else:
        await session.delete(link)
    await _audit(session, user_id, linked=False)


async def _lock_chat(session: AsyncSession, chat_id: int) -> None:
    # The two-integer namespace is separate from account locks.
    await session.execute(
        text("SELECT pg_advisory_xact_lock(:namespace, hashint8(:chat_id))"),
        {"namespace": 154, "chat_id": chat_id},
    )


async def start_bot(
    session: AsyncSession, token: str, peer: TelegramPeer, chat_id: int, locale: Locale
) -> str | tuple[str, str]:
    """A known Telegram identity can connect immediately. New ones prove both sides."""
    if not 1 <= len(token) <= START_PAYLOAD_LIMIT:
        return LINK_REJECTED
    token_hash = _digest(token)
    user_id = await session.scalar(
        select(TelegramBotChallenge.user_id).where(
            TelegramBotChallenge.token_hash == token_hash
        )
    )
    if (
        user_id is None
        or not await lock_bot_user(session, user_id)
        or not await cross_border_allowed(session, user_id)
    ):
        return LINK_REJECTED
    challenge = await session.get(TelegramBotChallenge, user_id)
    if (
        challenge is None
        or challenge.token_hash != token_hash
        or challenge.expires_at <= clock.now()
        or challenge.confirmation_hash is not None
    ):
        return LINK_REJECTED
    await _lock_chat(session, chat_id)
    owners = set(
        await session.scalars(
            select(TelegramLink.user_id).where(
                or_(
                    TelegramLink.telegram_user_id == peer.id,
                    TelegramLink.bot_chat_id == chat_id,
                )
            )
        )
    )
    link = await session.get(TelegramLink, user_id)
    if owners - {user_id} or (
        link is not None
        and not await _connect(session, user_id, peer.id, chat_id, locale)
    ):
        return LINK_REJECTED
    if link is not None:
        await session.delete(challenge)
        return LINK_CONNECTED
    # Only the Telegram chat sees this code. Submitting it requires the
    # authenticated Campus account that issued the original link.
    code = secrets.token_urlsafe(32)
    challenge.confirmation_hash = _digest(code)
    challenge.telegram_user_id = peer.id
    challenge.chat_id = chat_id
    challenge.locale = locale
    return LINK_CONFIRMATION, code


async def confirm_bot(session: AsyncSession, user_id: UUID, code: str) -> None:
    if not await lock_bot_user(session, user_id) or not await cross_border_allowed(
        session, user_id
    ):
        raise ProblemError(BOT_CONSENT_REQUIRED)
    challenge = await session.get(TelegramBotChallenge, user_id)
    if (
        challenge is None
        or challenge.expires_at <= clock.now()
        or challenge.confirmation_hash != _digest(code.strip())
        or challenge.telegram_user_id is None
        or challenge.chat_id is None
    ):
        raise ProblemError(BOT_LINK_INVALID)
    await _lock_chat(session, challenge.chat_id)
    if not await _connect(
        session,
        user_id,
        challenge.telegram_user_id,
        challenge.chat_id,
        cast("Locale", challenge.locale or "en"),
    ):
        raise ProblemError(BOT_LINK_INVALID)
    await session.delete(challenge)


async def stop_bot(session: AsyncSession, telegram_user_id: int, chat_id: int) -> None:
    chat_binding = (
        TelegramLink.telegram_user_id == telegram_user_id,
        TelegramLink.bot_chat_id == chat_id,
    )
    pending_binding = (
        TelegramBotChallenge.telegram_user_id == telegram_user_id,
        TelegramBotChallenge.chat_id == chat_id,
    )
    users = await session.scalars(
        select(TelegramLink.user_id)
        .where(*chat_binding)
        .union(select(TelegramBotChallenge.user_id).where(*pending_binding))
    )
    for user_id in sorted(users):
        await lock_bot_user(session, user_id)
        link = await session.scalar(
            select(TelegramLink)
            .where(TelegramLink.user_id == user_id, *chat_binding)
            .execution_options(populate_existing=True)
        )
        if link is not None:
            await disconnect_bot(session, user_id)
        else:
            await session.execute(
                delete(TelegramBotChallenge).where(
                    TelegramBotChallenge.user_id == user_id, *pending_binding
                )
            )
