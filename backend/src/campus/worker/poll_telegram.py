"""Run the Telegram long poller for a development bot."""

import asyncio

from campus.core.config import get_settings
from campus.core.db import create_engine, create_session_factory
from campus.core.observability import configure_observability
from campus.core.telegram_bot import TelegramBotApi
from campus.modules.identity import bot_enabled, poll_updates


async def main() -> None:
    settings = get_settings()
    if settings.telegram_bot_mode != "polling" or not bot_enabled(settings):
        raise SystemExit(
            "Configure the Telegram bot with CAMPUS_TELEGRAM_BOT_MODE=polling."
        )
    configure_observability(settings, process="telegram-poller")
    engine = create_engine(settings)
    try:
        await poll_updates(create_session_factory(engine), TelegramBotApi(settings))
    finally:
        await engine.dispose()


if __name__ == "__main__":
    asyncio.run(main())
