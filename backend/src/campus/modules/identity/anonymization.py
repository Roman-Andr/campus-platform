"""Erase personal data and credentials while preserving references to the user."""

from datetime import datetime

from sqlalchemy import delete, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.anonymization import DELETED_USER_NAME
from campus.core.idempotency import IdempotencyKey
from campus.core.mail import MAIL_TOPIC
from campus.core.outbox import OutboxMessage, add_message
from campus.modules.identity.affiliations import Affiliation
from campus.modules.identity.models import (
    Block,
    HiddenSkillMatch,
    NameChange,
    RecoveryCode,
    RefreshToken,
    SecondFactor,
    Session,
    SignInActivity,
    SignInCode,
    TelegramBotChallenge,
    TelegramLink,
    User,
    UserEmail,
    UserSkill,
)
from campus.modules.identity.session_events import SESSIONS_REVOKED


async def erase_identity(
    session: AsyncSession, user: User, *, anonymized_at: datetime
) -> None:
    # Lock device sessions before deleting their refresh tokens, matching refresh.
    session_ids = list(
        await session.scalars(
            select(Session.id)
            .where(Session.user_id == user.id)
            .order_by(Session.id)
            .with_for_update()
        )
    )
    addresses = set(
        await session.scalars(
            select(UserEmail.email).where(UserEmail.user_id == user.id)
        )
    )
    addresses.add(user.email)
    await session.execute(
        delete(OutboxMessage).where(
            OutboxMessage.topic == MAIL_TOPIC,
            OutboxMessage.payload["to"].as_string().in_(addresses),
        )
    )
    await session.execute(
        delete(SignInCode).where(
            or_(SignInCode.user_id == user.id, SignInCode.email.in_(addresses))
        )
    )
    for table in (
        SignInActivity,
        UserSkill,
        UserEmail,
        NameChange,
        RecoveryCode,
        SecondFactor,
        TelegramBotChallenge,
        TelegramLink,
        Affiliation,
    ):
        await session.execute(delete(table).where(table.user_id == user.id))
    await session.execute(
        delete(Block).where(
            or_(Block.blocker_id == user.id, Block.blocked_id == user.id)
        )
    )
    await session.execute(
        delete(IdempotencyKey).where(IdempotencyKey.scope == str(user.id))
    )
    await session.execute(
        delete(HiddenSkillMatch).where(
            or_(
                HiddenSkillMatch.user_id == user.id,
                HiddenSkillMatch.match_id == user.id,
            )
        )
    )
    await session.execute(
        delete(RefreshToken).where(RefreshToken.session_id.in_(session_ids))
    )
    await session.execute(delete(Session).where(Session.id.in_(session_ids)))
    if session_ids:
        add_message(
            session,
            SESSIONS_REVOKED,
            {"user_id": str(user.id), "session_ids": [str(sid) for sid in session_ids]},
        )

    user.anonymized_at = anonymized_at
    user.deletion_due_at = None
    user.deletion_retry_at = None
    user.last_sign_in_at = None
    user.status_confirmed_at = None
    user.status_opening_reminder_year = None
    user.status_final_reminder_year = None
    # Keep a non-routable placeholder in the unique primary address column.
    user.email = f"{user.id}@deleted.invalid"
    user.first_name = DELETED_USER_NAME
    user.last_name = ""
    user.city_id = None
    user.faculty_id = None
    user.dormitory_id = None
    user.course = None
    user.message_policy = "related"
    user.area_privacy = "related"
