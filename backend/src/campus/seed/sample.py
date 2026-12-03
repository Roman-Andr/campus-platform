"""Standalone CLI for a dedicated synthetic PostgreSQL database."""

import argparse
import asyncio
import json
import sys
from collections.abc import Mapping, Sequence
from datetime import timedelta
from random import Random
from time import monotonic
from typing import Any

from pydantic import ValidationError
from sqlalchemy import select, text
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Settings, get_settings
from campus.core.db import create_engine, create_session_factory
from campus.modules import chat, identity, listings, reputation
from campus.seed.sample_accounts import create_accounts
from campus.seed.sample_chats import archived_message_time, create_chats
from campus.seed.sample_listings import create_listings
from campus.seed.sample_options import ACCOUNT_TYPES, SCENARIOS, SampleOptions
from campus.seed.sample_verify import SampleError, verify_sample

DATABASE_PREFIX = "campus_test_"


async def guard_database(session: AsyncSession, *, generate: bool) -> None:
    database = await session.scalar(select(text("current_database()")))
    if not database or not database.startswith(DATABASE_PREFIX):
        raise SampleError(f"the database name must begin with {DATABASE_PREFIX}")
    await session.execute(
        text("SELECT pg_advisory_xact_lock(hashtextextended('campus.seed.sample', 0))")
    )
    if generate:
        for model in (identity.User, listings.Listing, chat.Chat):
            if await session.scalar(select(model.id).limit(1)) is not None:
                raise SampleError("generation requires an empty application database")


async def run_sample(
    settings: Settings,
    *,
    dedicated_database: bool,
    options: SampleOptions | None,
) -> Mapping[str, Any]:
    if settings.environment not in ("test", "staging") or not dedicated_database:
        raise SampleError(
            "requires CAMPUS_ENVIRONMENT=test or staging and --dedicated-database"
        )
    if settings.database_url is None:
        raise SampleError("CAMPUS_DATABASE_URL is required")
    started = monotonic()
    now = clock.now()
    engine = create_engine(settings, pooled=False)
    try:
        async with create_session_factory(engine)() as session, session.begin():
            await guard_database(session, generate=options is not None)
            if options is not None:
                rng = Random(options.seed)  # noqa: S311 - fixture sampling
                joined_at = min(
                    archived_message_time(settings, now),
                    now - settings.listing_lifetime,
                ) - timedelta(days=1)
                accounts = await create_accounts(
                    session,
                    options,
                    rng,
                    now,
                    joined_at=joined_at,
                    points_start_units=settings.points_start_units,
                )
                await create_listings(
                    session, accounts, options, settings, rng, now=now
                )
                await create_chats(session, accounts, options, settings, now)
                await reputation.refresh_aggregates(
                    session, (account.id for account in accounts), settings, now
                )
            report = await verify_sample(session, settings, now)
            if options is not None and report["accounts"] != options.accounts:
                raise SampleError(
                    "persisted account count does not equal the requested volume"
                )
    finally:
        await engine.dispose()
    return {
        **report,
        "duration_seconds": round(monotonic() - started, 3),
        "options": options.model_dump() if options is not None else None,
    }


def parse_arguments(argv: Sequence[str] | None) -> argparse.Namespace:
    defaults = SampleOptions()
    parser = argparse.ArgumentParser(prog="campus-sample", description=__doc__)
    parser.add_argument(
        "--dedicated-database",
        action="store_true",
        help="confirm the target is a dedicated synthetic database",
    )
    commands = parser.add_subparsers(dest="command", required=True)
    generate = commands.add_parser(
        "generate", help="generate and verify in one transaction"
    )
    generate.add_argument("--seed", type=int, default=defaults.seed)
    generate.add_argument("--accounts", type=int, default=defaults.accounts)
    generate.add_argument(
        "--listings-per-account", type=int, default=defaults.listings_per_account
    )
    generate.add_argument(
        "--messages-per-chat", type=int, default=defaults.messages_per_chat
    )
    generate.add_argument(
        "--archive-percent", type=int, default=defaults.archive_percent
    )
    generate.add_argument("--event-capacity", type=int, default=defaults.event_capacity)
    generate.add_argument(
        "--account-weights",
        nargs=len(ACCOUNT_TYPES),
        type=int,
        default=defaults.account_weights,
        metavar=ACCOUNT_TYPES,
    )
    generate.add_argument(
        "--scenario-weights",
        nargs=len(SCENARIOS),
        type=int,
        default=defaults.scenario_weights,
        metavar=SCENARIOS,
    )
    commands.add_parser("verify", help="check an existing synthetic snapshot")
    return parser.parse_args(argv)


def main(argv: Sequence[str] | None = None) -> None:
    args = vars(parse_arguments(argv))
    command = args.pop("command")
    dedicated = args.pop("dedicated_database")
    started = monotonic()
    try:
        options = SampleOptions.model_validate(args) if command == "generate" else None
        report = asyncio.run(
            run_sample(get_settings(), dedicated_database=dedicated, options=options)
        )
    except (
        SampleError,
        ValidationError,
        SQLAlchemyError,
        OSError,
        ValueError,
    ) as error:
        detail = str(error) if isinstance(error, SampleError) else type(error).__name__
        if isinstance(error, ValidationError) and command == "generate":
            # Include invalid option names, but never values or database URLs.
            detail += (
                " ("
                + ", ".join(
                    ".".join(map(str, item["loc"])) or item["msg"]
                    for item in error.errors(include_input=False)
                )
                + ")"
            )
        sys.stderr.write(
            json.dumps(
                {
                    "error": detail,
                    "duration_seconds": round(monotonic() - started, 3),
                }
            )
            + "\n"
        )
        raise SystemExit(1) from None
    sys.stdout.write(json.dumps(report, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
