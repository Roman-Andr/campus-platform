"""Acceptance checks of the standalone synthetic-data CLI."""

import asyncio
from random import Random
from typing import Any

import pytest
from pydantic import SecretStr
from sqlalchemy import select, text
from sqlalchemy.engine import make_url
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Environment, Settings
from campus.core.db import create_engine, create_session_factory
from campus.core.web import ProblemError
from campus.modules import chat, identity, listings
from campus.seed import sample
from campus.seed.sample_listings import EXAMPLES, LOAD_EVENT_TITLE, examples
from campus.seed.sample_options import SampleOptions
from campus.seed.sample_verify import SampleError, verify_sample
from tests.database import (
    asyncpg_url,
    create_database,
    drop_database,
    unique_database_name,
)

TINY = SampleOptions(accounts=16, event_capacity=3, messages_per_chat=4)


@pytest.mark.parametrize(
    ("environment", "dedicated"),
    [("production", True), ("development", True), ("test", False)],
)
async def test_requires_dedicated_nonproduction_environment(
    environment: Environment, dedicated: bool
) -> None:
    with pytest.raises(SampleError, match="CAMPUS_ENVIRONMENT"):
        await sample.run_sample(
            Settings(environment=environment),
            dedicated_database=dedicated,
            options=TINY,
        )


def test_same_seed_repeats_tiny_plan() -> None:
    same = Random(TINY.seed)  # noqa: S311 - fixture sampling
    different = Random(TINY.seed + 1)  # noqa: S311 - fixture sampling
    first = list(examples(TINY, same))
    same.seed(TINY.seed)
    assert first == list(examples(TINY, same))
    assert first != list(examples(TINY, different))
    assert len(first) == len(EXAMPLES) + TINY.accounts


def test_cli_reports_invalid_input(capsys: pytest.CaptureFixture[str]) -> None:
    with pytest.raises(SystemExit) as result:
        sample.main(["--dedicated-database", "generate", "--accounts", "3"])
    assert result.value.code == 1
    assert "accounts" in capsys.readouterr().err


async def test_dedicated_database_name_is_required() -> None:
    session = AsyncSession()
    # Point the name check at an explicitly unrelated database identifier.
    with pytest.MonkeyPatch.context() as patch:

        async def outside_test_namespace(*_args: Any, **_kwargs: Any) -> str:
            return "campus_pilot"

        patch.setattr(session, "scalar", outside_test_namespace)
        with pytest.raises(SampleError, match="database name"):
            await sample.guard_database(session, generate=True)


async def logical_links(session: AsyncSession) -> list[tuple[Any, ...]]:
    result = await session.execute(
        text("""
        SELECT l.title, author.email, participant.email, i.status
        FROM listing_interaction i JOIN listing l ON l.id = i.listing_id
        JOIN identity_user author ON l.author_id = author.id
        JOIN identity_user participant ON i.participant_id = participant.id
        ORDER BY 1, 2, 3, 4
    """)
    )
    return [tuple(row) for row in result]


async def test_tiny_generation_and_verify(
    database_url: str,
    session: AsyncSession,
    template_database: str,
) -> None:
    settings = Settings(environment="test", database_url=SecretStr(database_url))
    results = await asyncio.gather(
        sample.run_sample(settings, dedicated_database=True, options=TINY),
        sample.run_sample(settings, dedicated_database=True, options=TINY),
        return_exceptions=True,
    )
    successful = [report for report in results if not isinstance(report, BaseException)]
    assert len(successful) == 1, results
    (first,) = successful
    (rejected,) = [error for error in results if isinstance(error, BaseException)]
    assert isinstance(rejected, SampleError)
    assert "empty application database" in str(rejected)
    assert first["accounts"] == 16
    assert first["profile_aggregates"] == 16
    assert first["roles"] == {role.value: 1 for role in identity.Role}
    assert first["chats"][chat.PERSONAL_KIND] == TINY.accounts - 1
    assert len(first["accounts_by_city"]) == 4
    assert len(first["listings_by_scenario"]) == 5
    assert len(first["listings_by_kind"]) == 7
    assert first["messages"] == {"active": 45, "archived": 15}
    assert first["percentages"]["messages"] == {"active": 75, "archived": 25}
    assert first["load_event"]["capacity"] == 3
    assert all(first["reviews"].values())
    assert not await session.scalar(text("SELECT count(*) FROM outbox_message"))
    assert not await session.scalar(text("SELECT count(*) FROM deadline"))

    # Compare logical identities, independent of generated UUIDs and wall time.
    links = await logical_links(session)
    url = make_url(database_url)
    other = unique_database_name()
    await create_database(url, other, template_database)
    try:
        second_settings = Settings(
            environment="test", database_url=SecretStr(asyncpg_url(url, other))
        )
        second = await sample.run_sample(
            second_settings, dedicated_database=True, options=TINY
        )
        assert first["listings_by_kind"] == second["listings_by_kind"]
        assert first["load_event"]["id"] != second["load_event"]["id"]
        engine = create_engine(second_settings, pooled=False)
        try:
            async with create_session_factory(engine)() as other_session:
                assert links == await logical_links(other_session)
        finally:
            await engine.dispose()
    finally:
        await drop_database(url, other)

    verified = await sample.run_sample(settings, dedicated_database=True, options=None)
    assert verified["messages"] == first["messages"]
    await assert_dormitory_access(session)
    await assert_invariant_failures(session, settings)

    # PostgreSQL allows a duplicate archive sequence under a different UUID.
    await session.execute(
        text("""
        INSERT INTO chat_message_archive
            (created_at, id, chat_id, sender_id, client_id, sequence, text, version)
        SELECT created_at, uuidv7(), chat_id, sender_id, uuidv7(),
               sequence, text, version
        FROM chat_message_archive LIMIT 1
    """)
    )
    await session.commit()
    with pytest.raises(SampleError, match="message sequences"):
        await sample.run_sample(settings, dedicated_database=True, options=None)


async def assert_dormitory_access(session: AsyncSession) -> None:
    card = (
        await session.scalars(
            select(listings.Listing)
            .where(listings.Listing.visibility == listings.Visibility.DORMITORY)
            .order_by(listings.Listing.title)
            .limit(1)
        )
    ).one()
    peers = await session.scalars(
        select(identity.User)
        .join(identity.Affiliation, identity.Affiliation.user_id == identity.User.id)
        .where(
            identity.Affiliation.dormitory_id == card.dormitory_id,
            identity.Affiliation.state == identity.AffiliationState.CONFIRMED,
            identity.User.id != card.author_id,
        )
        .limit(1)
    )
    assert (await listings.readable(session, card.id, peers.one())).id == card.id
    employee = (
        await session.scalars(
            select(identity.User)
            .where(identity.User.account_type == "employee")
            .limit(1)
        )
    ).one()
    outside_student = (
        await session.scalars(
            select(identity.User)
            .where(
                identity.User.account_type == "student",
                identity.User.city_id != card.city_id,
                ~identity.User.id.in_(select(identity.RoleAssignment.user_id)),
            )
            .limit(1)
        )
    ).one()
    for user in (employee, outside_student):
        with pytest.raises(ProblemError) as denied:
            await listings.readable(session, card.id, user)
        assert denied.value.problem_type.status == 404


async def assert_invariant_failures(session: AsyncSession, settings: Settings) -> None:
    cases = (
        (
            "event places",
            "UPDATE listing SET event_registered = 1 WHERE title = :title",
        ),
        (
            "purchase shares",
            "UPDATE listing SET purchase_taken_units = 3 "
            "WHERE purchase_stage = 'collecting'",
        ),
        (
            "single executor",
            "UPDATE listing_interaction SET executor = false "
            "WHERE executor AND status = 'accepted'",
        ),
        (
            "history does not match",
            "UPDATE listing SET version = version + 1 WHERE title = :title",
        ),
        (
            "profile aggregate differs",
            "UPDATE reputation_profile_aggregate SET rating_count = rating_count + 1",
        ),
    )
    for message, mutation in cases:
        # Roll back each deliberate defect before moving to the next one.
        transaction = await session.begin_nested()
        try:
            await session.execute(text(mutation), {"title": LOAD_EVENT_TITLE})
            with pytest.raises(SampleError, match=message):
                await verify_sample(session, settings, clock.now())
        finally:
            await transaction.rollback()


async def test_failed_generation_rolls_back(
    database_url: str, session: AsyncSession, monkeypatch: pytest.MonkeyPatch
) -> None:
    async def reject(*_args: Any) -> None:
        raise SampleError("forced verifier failure")

    monkeypatch.setattr(sample, "verify_sample", reject)
    settings = Settings(environment="test", database_url=SecretStr(database_url))
    with pytest.raises(SampleError, match="forced verifier failure"):
        await sample.run_sample(settings, dedicated_database=True, options=TINY)
    assert not await session.scalar(text("SELECT count(*) FROM identity_user"))
