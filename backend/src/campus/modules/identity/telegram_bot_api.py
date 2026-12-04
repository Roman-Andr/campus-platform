"""Account-owner endpoints for the Telegram notification channel."""

from fastapi import Request, Response

from campus.core import clock
from campus.core.web import DbSession, Problem, ProblemError, api_router
from campus.core.web.auth import CurrentUser
from campus.modules.identity.consents import cross_border_allowed
from campus.modules.identity.models import TelegramBotChallenge, TelegramLink
from campus.modules.identity.telegram_bot import (
    BOT_DISABLED,
    TelegramBotConfirmation,
    TelegramBotLinkUrl,
    TelegramBotStatus,
    bot_enabled,
    confirm_bot,
    disconnect_bot,
    issue_link,
    lock_bot_user,
)

router = api_router(prefix="/me/telegram-bot", tags=["Profile"])


@router.get("")
async def get_telegram_bot(
    request: Request, session: DbSession, principal: CurrentUser
) -> TelegramBotStatus:
    enabled = bot_enabled(request.app.state.settings)
    link = await session.get(TelegramLink, principal.user_id)
    challenge = await session.get(TelegramBotChallenge, principal.user_id)
    return TelegramBotStatus(
        enabled=enabled,
        linked=link is not None and link.bot_chat_id is not None,
        consent_allowed=await cross_border_allowed(session, principal.user_id),
        confirmation_pending=bool(
            challenge
            and challenge.confirmation_hash
            and challenge.expires_at > clock.now()
        ),
    )


@router.post(
    "/link",
    responses={
        403: {"model": Problem, "description": "Cross-border consent is required."},
        409: {"model": Problem, "description": "The bot is already connected."},
        503: {"model": Problem, "description": "The bot is disabled."},
    },
)
async def create_telegram_bot_link(
    request: Request, session: DbSession, principal: CurrentUser
) -> TelegramBotLinkUrl:
    return await issue_link(session, principal.user_id, request.app.state.settings)


@router.post(
    "/confirm",
    status_code=204,
    responses={
        403: {"model": Problem, "description": "Cross-border consent is required."},
        409: {"model": Problem, "description": "Invalid or expired confirmation."},
        503: {"model": Problem, "description": "The bot is disabled."},
    },
)
async def confirm_telegram_bot(
    data: TelegramBotConfirmation,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
) -> Response:
    if not bot_enabled(request.app.state.settings):
        raise ProblemError(BOT_DISABLED)
    await confirm_bot(session, principal.user_id, data.code)
    return Response(status_code=204)


@router.delete("", status_code=204)
async def delete_telegram_bot(session: DbSession, principal: CurrentUser) -> Response:
    if await lock_bot_user(session, principal.user_id):
        await disconnect_bot(session, principal.user_id)
    return Response(status_code=204)
