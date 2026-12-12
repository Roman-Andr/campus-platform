"""Transaction and process lifecycle for retained-event replay commands."""

import asyncio
from collections.abc import Awaitable, Callable

import structlog
from sqlalchemy.ext.asyncio import AsyncSession

from campus import modules
from campus.core.config import get_settings
from campus.core.db import create_engine, create_session_factory
from campus.core.observability import configure_observability


async def replay_events(
    callback: Callable[[AsyncSession], Awaitable[int]],
    logger_name: str,
    success_event: str,
) -> None:
    modules.import_all()
    engine = create_engine(get_settings())
    try:
        async with create_session_factory(engine)() as session, session.begin():
            count = await callback(session)
        structlog.get_logger(logger_name).info(success_event, count=count)
    finally:
        await engine.dispose()


def run_replay(replay: Callable[[], Awaitable[None]], *, process: str) -> None:
    configure_observability(get_settings(), process=process)
    asyncio.run(replay())
