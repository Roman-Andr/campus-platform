"""The account deletion worker and verified re-registration share one guard."""

import asyncio
import hashlib
import hmac
from datetime import timedelta
from uuid import UUID, uuid4

import httpx2
import pytest
import time_machine
from sqlalchemy import select
from taskiq import InMemoryBroker

from campus.core import clock
from campus.core.tasks import configure_broker, kick
from campus.modules.account_deletion import (
    ACCOUNT_DELETION_TASK,
    register_deletion_task,
)
from campus.modules.identity import User, UserEmail
from campus.modules.identity.registration_guard import (
    InheritedNoShow,
    RegistrationGuard,
    RegistrationGuardAddress,
)
from campus.modules.moderation.sanctions import lift_block
from campus.modules.reputation import (
    NoShowMark,
    NoShowStatus,
    rebuild_aggregates,
    trust_counters,
)
from tests.test_account_deletion import PATH, run_deletion
from tests.test_identity import Auth
from tests.test_listings import auth, borrower, owner, places, publish, reserve
from tests.test_moderation_admin import assert_problem, call
from tests.test_profile import Account
from tests.test_sanctions import REASON, block_account, moderator, uid

__all__ = ["auth", "borrower", "moderator", "owner", "places"]

SECOND = "second@staff.example"
BACKUP = "personal@example.net"


@pytest.fixture(autouse=True)
def allow_time_travel(auth: Auth) -> None:
    auth.settings = auth.settings.model_copy(
        update={"access_token_ttl": timedelta(days=90)}
    )
    auth.app.state.settings = auth.settings


async def add_addresses(account: Account) -> None:
    db = account.auth.db
    db.add_all(
        [
            UserEmail(
                user_id=uid(account),
                email=SECOND,
                kind="corporate",
                verified_at=clock.now(),
            ),
            UserEmail(
                user_id=uid(account),
                email=BACKUP,
                kind="backup",
                verified_at=clock.now(),
            ),
        ]
    )
    await db.commit()


async def add_marks(subject: Account, reporter: Account) -> None:
    for status in NoShowStatus:
        listing = await publish(reporter)
        reservation = await reserve(subject, listing)
        assert reservation.status_code == 201, reservation.text
        subject.auth.db.add(
            NoShowMark(
                listing_id=UUID(listing["id"]),
                interaction_id=UUID(reservation.json()["id"]),
                subject_id=uid(subject),
                reporter_id=uid(reporter),
                status=status,
                reason="Meeting missed",
                disputed_at=clock.now() if status == NoShowStatus.DISPUTED else None,
                removed_at=clock.now() if status == NoShowStatus.REMOVED else None,
            )
        )
        await subject.auth.db.commit()


async def queue_deletion(account: Account) -> None:
    response = await call(account, "POST", PATH)
    assert response.status_code == 200, response.text


async def worker_run(auth: Auth) -> None:
    broker = InMemoryBroker()
    configure_broker(broker, auth.settings)
    register_deletion_task(broker, auth.settings)
    broker.is_worker_process = True
    await broker.startup()
    try:
        await kick(broker, ACCOUNT_DELETION_TASK)
        await broker.wait_all()
    finally:
        await broker.shutdown()


async def reputation(viewer: Account, user: UUID) -> dict[str, object]:
    response = await viewer.auth.client.get(
        f"/api/v1/users/{user}/reputation", headers=viewer.headers
    )
    assert response.status_code == 200, response.text
    body: dict[str, object] = response.json()
    return body


@pytest.mark.parametrize("use_secondary", [False, True])
async def test_both_corporate_addresses_restore_the_counted_no_show(
    owner: Account, borrower: Account, *, use_secondary: bool
) -> None:
    auth = owner.auth
    original = await auth.db.get_one(User, uid(owner))
    primary = original.email
    await add_addresses(owner)
    with time_machine.travel(clock.now(), tick=False) as travel:
        marked_at = clock.now()
        await add_marks(owner, borrower)
        await queue_deletion(owner)
        travel.shift(auth.settings.account_deletion_delay)
        assert await run_deletion(auth) == 1
        auth.db.expire_all()
        assert (await auth.db.get_one(User, uid(owner))).email.endswith(
            "@deleted.invalid"
        )
        assert not (
            await auth.db.scalars(
                select(UserEmail).where(UserEmail.user_id == uid(owner))
            )
        ).all()

        key = auth.settings.registration_guard_secret
        assert key is not None
        digests = set(
            await auth.db.scalars(select(RegistrationGuardAddress.address_hash))
        )
        assert digests == {
            hmac.digest(
                key.get_secret_value().encode(), address.encode(), "sha256"
            ).hex()
            for address in (primary, SECOND)
        }
        assert not digests & {
            hashlib.sha256(address.encode()).hexdigest()
            for address in (primary, SECOND, BACKUP)
        }
        guard = (await auth.db.scalars(select(RegistrationGuard))).one()
        assert guard.no_shows == [{"at": marked_at.isoformat(), "kind": "giveaway"}]
        await auth.db.rollback()

        tokens = await auth.login(email=SECOND if use_secondary else primary)
        restored = uid(Account(auth, tokens))
        assert restored != uid(owner)
        await rebuild_aggregates(auth.db, auth.settings)
        await auth.db.commit()
        assert (await reputation(borrower, restored))["no_shows"] == 1
        assert (await reputation(borrower, restored))["rating_state"] == "few_reviews"
        assert await trust_counters(auth.db, restored, clock.now()) == (0, 1)
        assert (
            await auth.db.scalars(select(RegistrationGuard.user_id))
        ).one() == restored


@pytest.mark.parametrize("end_in_days", [45, 31, None])
async def test_re_registration_restores_only_active_blocks(
    owner: Account, moderator: Account, *, end_in_days: int | None
) -> None:
    auth = owner.auth
    email = (await auth.db.get_one(User, uid(owner))).email
    await auth.db.rollback()
    with time_machine.travel(clock.now(), tick=False) as travel:
        ends_at = clock.now() + timedelta(days=end_in_days) if end_in_days else None
        old = await block_account(
            moderator, owner, ends_at=ends_at.isoformat() if ends_at else None
        )
        assert_problem(await owner.me(), 401, "unauthorized")
        blocked = Account(auth, await auth.login(email=email))
        assert_problem(await blocked.me(), 403, "account_blocked")
        await queue_deletion(blocked)
        travel.shift(auth.settings.account_deletion_delay)
        assert await run_deletion(auth) == 1
        if end_in_days == 31:
            travel.shift(timedelta(days=1))
        tokens = await auth.login(email=email)
        restored = Account(auth, tokens)
        if end_in_days == 31:
            assert tokens["account_block"] is None
            assert (await restored.me()).status_code == 200
            return
        block = tokens["account_block"]
        assert block["reason"] == REASON
        assert block["ends_at"] == old["ends_at"]
        assert_problem(await restored.me(), 403, "account_blocked")
        appeal_source = await call(
            restored, "GET", f"/appeals/decisions/{block['decision_id']}"
        )
        assert appeal_source.status_code == 200
        assert_problem(
            await call(restored, "GET", f"/appeals/decisions/{old['decision_id']}"),
            404,
            "not_found",
        )
        await lift_block(auth.db, UUID(old["decision_id"]))
        await auth.db.commit()
        assert (await restored.me()).status_code == 200


async def test_alias_claim_is_single_and_expiry_purges_the_guard(
    owner: Account, borrower: Account
) -> None:
    auth = owner.auth
    primary = (await auth.db.get_one(User, uid(owner))).email
    await add_addresses(owner)
    accepted = await auth.documents()

    async def register(email: str, code: str) -> httpx2.Response:
        return await auth.post(
            "/sign-in",
            {
                "email": email,
                "code": code,
                "device_id": str(uuid4()),
                "accepted_document_ids": accepted,
                "first_name": "Иван",
                "last_name": "Иванов",
            },
        )

    with time_machine.travel(clock.now(), tick=False) as travel:
        await add_marks(owner, borrower)
        await queue_deletion(owner)
        travel.shift(auth.settings.account_deletion_delay)
        assert await run_deletion(auth) == 1

        primary_code = await auth.code(primary)
        second_code = await auth.code(SECOND)
        first, second = await asyncio.gather(
            register(primary, primary_code), register(SECOND, second_code)
        )
        assert sorted([first.status_code, second.status_code]) == [200, 409]
        winner, loser = (first, second) if first.status_code == 200 else (second, first)
        loser_email = SECOND if first.status_code == 200 else primary
        assert_problem(loser, 409, "email_conflict")
        restored = UUID(winner.json()["user"]["id"])
        assert (await reputation(borrower, restored))["no_shows"] == 1

        travel.shift(
            auth.settings.registration_guard_retention - timedelta(microseconds=1)
        )
        await worker_run(auth)
        assert (
            await auth.db.scalars(select(RegistrationGuard))
        ).one().user_id == restored
        await auth.db.rollback()
        travel.shift(timedelta(microseconds=1))
        await worker_run(auth)
        assert not (await auth.db.scalars(select(RegistrationGuard))).all()
        assert not (await auth.db.scalars(select(RegistrationGuardAddress))).all()
        assert (
            await auth.db.scalars(select(InheritedNoShow))
        ).one().user_id == restored
        await auth.db.rollback()
        clean = Account(auth, await auth.login(email=loser_email))
        assert (await reputation(clean, uid(clean)))["no_shows"] == 0


async def test_second_deletion_carries_marks_and_preserves_alias_expiry(
    owner: Account, borrower: Account
) -> None:
    auth = owner.auth
    primary = (await auth.db.get_one(User, uid(owner))).email
    await add_addresses(owner)

    with time_machine.travel(clock.now(), tick=False) as travel:
        await add_marks(owner, borrower)
        await queue_deletion(owner)
        travel.shift(auth.settings.account_deletion_delay)
        assert await run_deletion(auth) == 1
        first_expiry = clock.now() + auth.settings.registration_guard_retention

        restored = Account(auth, await auth.login(email=SECOND))
        await queue_deletion(restored)
        travel.shift(auth.settings.account_deletion_delay)
        assert await run_deletion(auth) == 1
        expires = set(
            await auth.db.scalars(select(RegistrationGuardAddress.expires_at))
        )
        assert expires == {
            first_expiry,
            clock.now() + auth.settings.registration_guard_retention,
        }
        assert not (await auth.db.scalars(select(InheritedNoShow))).all()
        await auth.db.rollback()

        reregistered = await auth.login(email=primary)
        current = UUID(reregistered["user"]["id"])
        assert (await reputation(borrower, current))["no_shows"] == 1
