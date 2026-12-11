"""Retention of sign-in codes, sessions and refresh tokens.

Run by the cleanup task (``CAMPUS_CLEANUP_CRON``):

- a sign-in code is deleted ``sign_in_code_retention`` after it expires;
  a deleted code reads as expired, so nothing changes for the client;
- a session is finished when it is revoked or its newest refresh token
  has expired (the chain cannot be continued). It is deleted with all its
  refresh tokens ``session_retention`` after that; an old token of a
  deleted session is rejected just as one of a revoked session;
- a used refresh token of a live session is kept until
  ``refresh_token_reuse_window`` after its own expiry: its reuse revokes
  the session (theft detection). Afterwards it is deleted, so a long-lived
  session does not keep every token it has ever rotated.

Every rule deletes by a cutoff in the past, so a repeated or concurrent
run deletes nothing more.
"""

from datetime import timedelta

from sqlalchemy import and_, delete, exists, or_, select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from campus.core import clock
from campus.core.config import DASHBOARD_MAU_DAYS, Settings
from campus.core.retention import delete_batches
from campus.core.tasks import register_cleanup
from campus.modules.identity.models import (
    RefreshToken,
    Session,
    SignInActivity,
    SignInCode,
    TelegramBotChallenge,
    TelegramBotUpdateReceipt,
    TelegramLaunchUse,
)


def _rowcount(result: object) -> int:
    return int(getattr(result, "rowcount", 0))


@register_cleanup("identity")
async def delete_expired_credentials(
    sessions: async_sessionmaker[AsyncSession], settings: Settings
) -> dict[str, int]:
    """Delete expired codes, finished sessions and stale used tokens."""
    now = clock.now()
    session_cutoff = now - settings.session_retention
    codes = await delete_batches(
        sessions,
        settings,
        SignInCode,
        SignInCode.expires_at <= now - settings.sign_in_code_retention,
    )
    report = {"sign_in_codes": codes, "sessions": 0, "refresh_tokens": 0}
    for _ in range(settings.cleanup_max_batches):
        async with sessions() as db, db.begin():
            # A refresh or sign-out holds the session lock until its commit.
            finished = (
                await db.scalars(
                    select(Session.id)
                    .where(
                        or_(
                            Session.revoked_at <= session_cutoff,
                            and_(
                                Session.created_at <= session_cutoff,
                                ~exists().where(
                                    RefreshToken.session_id == Session.id,
                                    RefreshToken.expires_at > session_cutoff,
                                ),
                            ),
                        )
                    )
                    .order_by(Session.id)
                    .limit(settings.cleanup_batch_size)
                    .with_for_update(skip_locked=True)
                )
            ).all()
            session_tokens = await db.execute(
                delete(RefreshToken).where(RefreshToken.session_id.in_(finished))
            )
            await db.execute(delete(Session).where(Session.id.in_(finished)))
            deleted_tokens = _rowcount(session_tokens)
        report["sessions"] += len(finished)
        report["refresh_tokens"] += deleted_tokens
        if len(finished) < settings.cleanup_batch_size:
            break
    report["refresh_tokens"] += await delete_batches(
        sessions,
        settings,
        RefreshToken,
        and_(
            RefreshToken.used_at.is_not(None),
            RefreshToken.expires_at <= now - settings.refresh_token_reuse_window,
        ),
    )
    return report


@register_cleanup("telegram")
async def delete_expired_telegram_launches(
    sessions: async_sessionmaker[AsyncSession], settings: Settings
) -> dict[str, int]:
    now = clock.now()
    return {
        "launches": await delete_batches(
            sessions, settings, TelegramLaunchUse, TelegramLaunchUse.expires_at <= now
        ),
        "bot_challenges": await delete_batches(
            sessions,
            settings,
            TelegramBotChallenge,
            TelegramBotChallenge.expires_at <= now,
        ),
        "bot_updates": await delete_batches(
            sessions,
            settings,
            TelegramBotUpdateReceipt,
            TelegramBotUpdateReceipt.expires_at <= now,
        ),
    }


@register_cleanup("sign_in_activity")
async def delete_old_sign_in_activity(
    sessions: async_sessionmaker[AsyncSession], settings: Settings
) -> dict[str, int]:
    """Keep the reporting period plus the rolling activity lookback."""
    cutoff = clock.now() - timedelta(
        days=settings.dashboard_max_days + DASHBOARD_MAU_DAYS
    )
    return {
        "events": await delete_batches(
            sessions, settings, SignInActivity, SignInActivity.occurred_at < cutoff
        )
    }
