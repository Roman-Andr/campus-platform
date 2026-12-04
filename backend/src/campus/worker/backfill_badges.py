"""Award badges for historical activity: python -m campus.worker.backfill_badges."""

import asyncio

import structlog

from campus import modules
from campus.core.config import get_settings
from campus.core.db import create_engine, create_session_factory
from campus.core.observability import configure_observability
from campus.modules.reputation import backfill_badges


async def backfill() -> None:
    modules.import_all()
    settings = get_settings()
    engine = create_engine(settings)
    try:
        count = await backfill_badges(create_session_factory(engine), settings)
        structlog.get_logger(__name__).info("badges_backfilled", count=count)
    finally:
        await engine.dispose()


def main() -> None:
    configure_observability(get_settings(), process="badge-backfill")
    asyncio.run(backfill())


if __name__ == "__main__":
    main()
