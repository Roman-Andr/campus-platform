"""Annual transitions on the dedicated PostgreSQL load stand."""

import json
from datetime import UTC, datetime
from importlib import import_module
from pathlib import Path
from types import ModuleType, SimpleNamespace
from uuid import UUID

import pytest
import time_machine
from pydantic import SecretStr
from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncEngine, AsyncSession

from campus.core.audit import AuditRecord
from campus.core.config import Settings
from campus.core.db import create_session_factory
from campus.core.deadlines import process_due_deadlines
from campus.modules import identity, listings, university
from campus.modules.identity.annual_status import (
    TRANSITION_DEFERRED,
    process_annual_status,
)
from campus.modules.listings.service import register_event
from campus.seed.sample import run_sample
from campus.seed.sample_options import SampleOptions
from campus.seed.sample_verify import SampleError

LOAD = Path(__file__).resolve().parents[2] / "infra/load"
COMMIT = "a" * 40
SAMPLE = SampleOptions(accounts=64, event_capacity=3, messages_per_chat=4)


@pytest.fixture
def trial(monkeypatch: pytest.MonkeyPatch, database_url: str) -> ModuleType:
    # The stand mounts the trial scripts alongside each other outside the backend.
    monkeypatch.syspath_prepend(str(LOAD))
    fixtures = import_module("fixtures")
    settings = Settings(
        environment="test",
        database_url=SecretStr(database_url),
        release=COMMIT,
        auth_secret_key=SecretStr("load-test-key-at-least-32-characters"),
    )
    monkeypatch.setattr(fixtures, "get_settings", lambda: settings)
    return fixtures


async def test_load_accounts_survive_midnight_and_verify_checks_rights(
    trial: ModuleType, engine: AsyncEngine, tmp_path: Path
) -> None:
    settings = trial.get_settings()
    sessions = create_session_factory(engine)
    args = SimpleNamespace(
        command="verify",
        manifest=tmp_path / "prepared.json",
        burst=tmp_path / "burst.json",
        output=tmp_path / "database.json",
    )
    with time_machine.travel("2026-12-12T23:59:30Z", tick=False) as time:
        await run_sample(settings, dedicated_database=True, options=SAMPLE)
        async with sessions() as session, session.begin():
            manifest, _ = await trial.prepare(
                session, settings, trial.Load.read(LOAD / "smoke.toml"), COMMIT
            )
            trial.save(args.manifest, manifest)
            peak = await session.get_one(listings.Listing, manifest["peak"])
            assert peak.author_id in manifest["authors"]
            author = peak.author_id
            participant = next(
                actor
                for actor in manifest["reads"]
                if UUID(actor) not in manifest["authors"]
            )

        time.move_to("2026-12-13T00:00:00Z")
        await process_annual_status(sessions, settings, reminders=False)
        time.move_to("2026-12-13T00:01:00Z")
        await process_due_deadlines(sessions, settings)
        async with sessions() as session, session.begin():
            peak = await session.get_one(listings.Listing, manifest["peak"])
            assert peak.event_capacity is not None
            burst = []
            for index, actor in enumerate(manifest["contenders"]):
                result = "full"
                if index < peak.event_capacity:
                    user = await session.get_one(identity.User, actor)
                    await register_event(session, peak, user, settings)
                    result = "registered"
                burst.append({"actor": actor, "result": result, "replay_match": True})
            trial.save(args.burst, burst)
        assert not await trial.run(args), args.output.read_text()

        # Keep the burst records and deadlines intact. Only account access changes.
        async with sessions() as session, session.begin():
            await session.execute(
                update(identity.User)
                .where(identity.User.id.in_([UUID(participant), author]))
                .values(status_confirmed_at=None)
            )
        await process_annual_status(sessions, settings, reminders=False)
        async with sessions() as session:
            user = await session.get_one(identity.User, UUID(participant))
            assert user.account_type == "alumni"
        assert await trial.run(args)
        errors = json.loads(args.output.read_text())["errors"]
        assert len(errors) == 2
        assert "participants" in errors[0]
        assert "listing authors" in errors[1]


async def test_preparation_rejects_stale_confirmation_at_local_cutoff(
    trial: ModuleType, session: AsyncSession
) -> None:
    settings = trial.get_settings()
    with time_machine.travel("2026-10-31T18:59:30Z", tick=False) as time:
        await run_sample(settings, dedicated_database=True, options=SAMPLE)
        await session.execute(
            update(identity.User).values(
                status_confirmed_at=datetime(2026, 8, 1, tzinfo=UTC)
            )
        )
        students = await session.execute(
            select(university.City.code, identity.User.id)
            .join(identity.User, identity.User.city_id == university.City.id)
            .where(identity.User.account_type == "student")
        )
        cities = {row.code: row.id for row in students}
        # Perm's confirmation window closes at 19:00 UTC, Moscow's at 21:00.
        errors = await trial.student_access_errors(
            session,
            settings,
            {cities["perm"]},
            {cities["moscow"]},
            datetime(2026, 10, 31, 19, tzinfo=UTC),
        )
        assert len(errors) == 1
        assert "participants" in errors[0]
        time.move_to("2026-10-31T20:59:30Z")
        with pytest.raises(SampleError, match="annual confirmation"):
            await trial.prepare(
                session, settings, trial.Load.read(LOAD / "smoke.toml"), COMMIT
            )


async def test_last_admin_deferred_transition_still_invalidates_trial(
    trial: ModuleType, engine: AsyncEngine
) -> None:
    settings = trial.get_settings()
    sessions = create_session_factory(engine)
    with time_machine.travel("2026-12-13T00:00:00Z", tick=False):
        await run_sample(settings, dedicated_database=True, options=SAMPLE)
        async with sessions() as session, session.begin():
            admin = (
                await session.scalars(
                    select(identity.RoleAssignment.user_id).where(
                        identity.RoleAssignment.role == identity.Role.ADMINISTRATOR
                    )
                )
            ).one()
            await session.execute(
                update(identity.User)
                .where(identity.User.id == admin)
                .values(status_confirmed_at=None)
            )
        await process_annual_status(sessions, settings, reminders=False)
        async with sessions() as session:
            assert (
                await session.get_one(identity.User, admin)
            ).account_type == "student"
            assert await session.scalar(
                select(AuditRecord.id).where(AuditRecord.action == TRANSITION_DEFERRED)
            )
            errors = await trial.student_access_errors(
                session, settings, set(), {admin}, datetime(2026, 12, 13, tzinfo=UTC)
            )
            assert len(errors) == 1
            assert "listing authors" in errors[0]
