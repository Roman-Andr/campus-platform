"""Affiliation permissions, transitions and concurrent HTTP requests."""

import asyncio
from datetime import UTC, datetime, timedelta
from uuid import UUID, uuid4

import httpx2
import pytest
import time_machine
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncEngine, AsyncSession

from campus.core.audit import AuditRecord
from campus.core.db import create_session_factory
from campus.core.deadlines import process_due_deadlines
from campus.core.outbox import OutboxMessage
from campus.core.web import CurrentUser, DbSession, api_router
from campus.modules.identity import Role, RoleAssignment, User, affiliations, profile
from campus.modules.identity.affiliations import (
    REMINDER_TYPE,
    Affiliation,
    AffiliationState,
    AreaKind,
    ConfirmationChannel,
    confirm_affiliation,
    revoke_user_affiliations,
)
from tests.affiliation_helpers import account_id, confirm_areas
from tests.panel import open_panel
from tests.test_identity import Auth
from tests.test_listings import borrower, move, owner, publish, request, reserve, staff
from tests.test_profile import Account, Places, auth, moscow_profile, places
from tests.test_role_assignment import post, scope_payload

__all__ = ["auth", "borrower", "owner", "places", "staff"]


async def claim_of(session: AsyncSession, user_id: UUID, kind: AreaKind) -> Affiliation:
    claim = await session.scalar(
        select(Affiliation).where(
            Affiliation.user_id == user_id, Affiliation.kind == kind
        )
    )
    assert claim is not None
    return claim


@pytest.mark.parametrize("kind", list(AreaKind))
@pytest.mark.parametrize("state", list(AffiliationState))
async def test_each_state_can_read_feed_and_publish(
    owner: Account, borrower: Account, kind: AreaKind, state: AffiliationState
) -> None:
    await confirm_areas(owner, kind)
    if state != AffiliationState.CLAIMED:
        await confirm_areas(borrower, kind)
        if state != AffiliationState.CONFIRMED:
            claim = await claim_of(borrower.auth.db, account_id(borrower), kind)
            claim.state = state
            if state == AffiliationState.REVOKED:
                claim.revocation_reason = "test_revocation"
            await borrower.auth.db.commit()
    city = await publish(owner, audience="community")
    closed = await publish(owner, visibility=kind)
    allowed = state == AffiliationState.CONFIRMED
    assert (await borrower.me()).json()[f"{kind}_affiliation"] == state
    detail = await request(borrower, "GET", f"/{closed['id']}")
    assert detail.status_code == (200 if allowed else 404)
    feed = (await request(borrower, "GET", f"?area={kind}")).json()
    assert (closed["id"] in {item["id"] for item in feed["items"]}) is allowed
    city_feed = (await request(borrower, "GET")).json()
    assert city["id"] in {item["id"] for item in city_feed["items"]}
    response = await request(
        borrower,
        "POST",
        "/giveaways",
        {
            "title": "A lamp",
            "description": "Collect on campus",
            "category_id": city["category_id"],
            "visibility": kind,
        },
    )
    assert response.status_code == (201 if allowed else 403), response.text
    if not allowed:
        assert response.headers["content-type"] == "application/problem+json"


@pytest.mark.parametrize("kind", list(AreaKind))
async def test_admin_reads_other_city_without_membership(
    owner: Account, borrower: Account, staff: Account, places: Places, kind: AreaKind
) -> None:
    await confirm_areas(owner, kind)
    closed = await publish(owner, visibility=kind, audience="community")
    assert (
        await borrower.put(
            {
                "city_id": str(places.perm),
                "dormitory_id": str(places.perm_dormitory),
                "faculty_id": str(places.perm_faculty),
                "course": 2,
            }
        )
    ).status_code == 200
    db = owner.auth.db
    db.add(RoleAssignment(user_id=account_id(borrower), role=Role.ADMINISTRATOR))
    db.add(RoleAssignment(user_id=account_id(staff), role=Role.MODERATOR))
    await db.commit()
    for account, allowed in ((borrower, True), (staff, False)):
        feed = (await request(account, "GET", f"?area={kind}")).json()
        assert (closed["id"] in {item["id"] for item in feed["items"]}) is allowed
        detail = await request(account, "GET", f"/{closed['id']}")
        assert detail.status_code == (200 if allowed else 404)
    assert (await reserve(borrower, closed)).status_code == 404


@pytest.mark.parametrize("kind", list(AreaKind))
async def test_headman_assignment_requires_exact_confirmed_area(
    owner: Account, borrower: Account, places: Places, kind: AreaKind
) -> None:
    db = owner.auth.db
    db.add(RoleAssignment(user_id=account_id(owner), role=Role.ADMINISTRATOR))
    await db.commit()
    await open_panel(db, owner.tokens)
    target = account_id(borrower)
    payload = scope_payload("headman", kind, places)
    denied = await post(owner, target, payload)
    assert denied.status_code == 403
    assert denied.headers["content-type"] == "application/problem+json"
    assert denied.json()["code"] == "affiliation_required"
    await confirm_areas(borrower, kind)
    wrong = await post(
        owner,
        target,
        {f"{kind}_id": str(getattr(places, f"perm_{kind}")), "role": "headman"},
    )
    assert wrong.status_code == 403
    assert (await post(owner, target, payload)).status_code == 201


async def test_profile_change_replays_once(owner: Account, places: Places) -> None:
    await confirm_areas(owner)
    user_id = account_id(owner)
    db = owner.auth.db
    old = (await claim_of(db, user_id, AreaKind.DORMITORY)).id
    await db.rollback()
    payload = moscow_profile(places, dormitory_id=None)
    key = str(uuid4())
    first = await owner.put(payload, key)
    replay = await owner.put(payload, key)
    assert first.status_code == replay.status_code == 200
    assert replay.headers["Idempotent-Replayed"] == "true"
    assert first.json() == replay.json()
    assert first.json()["dormitory_affiliation"] is None
    assert first.json()["faculty_affiliation"] == "confirmed"
    assert await db.get(Affiliation, old) is None
    count = await db.scalar(
        select(func.count())
        .select_from(AuditRecord)
        .where(
            AuditRecord.action == "identity.affiliation.revoked",
            AuditRecord.object_id == old,
        )
    )
    assert count == 1


@pytest.mark.parametrize("confirmation_first", [True, False])
async def test_profile_change_races_confirmation(
    owner: Account,
    places: Places,
    auth: Auth,
    monkeypatch: pytest.MonkeyPatch,
    confirmation_first: bool,
) -> None:
    user_id = account_id(owner)
    old = (await claim_of(auth.db, user_id, AreaKind.DORMITORY)).id
    await auth.db.rollback()
    router = api_router()

    @router.post("/api/v1/test-confirm/{claim_id}")
    async def confirm(
        claim_id: UUID, session: DbSession, principal: CurrentUser
    ) -> dict[str, str]:
        result = await confirm_affiliation(
            session,
            user_id=principal.user_id,
            claim_id=claim_id,
            channel=ConfirmationChannel.HEADMAN,
            actor_id=None,
            settings=auth.settings,
        )
        return {"state": result.state}

    auth.app.include_router(router)
    first_locked = asyncio.Event()
    second_started = asyncio.Event()
    original = affiliations.lock_affiliation_user

    async def first_lock(session: AsyncSession, user_id: UUID) -> User:
        result = await original(session, user_id)
        first_locked.set()
        await asyncio.wait_for(second_started.wait(), timeout=10)
        return result

    async def second_lock(session: AsyncSession, user_id: UUID) -> User:
        second_started.set()
        return await original(session, user_id)

    monkeypatch.setattr(
        affiliations,
        "lock_affiliation_user",
        first_lock if confirmation_first else second_lock,
    )
    monkeypatch.setattr(
        profile,
        "lock_affiliation_user",
        second_lock if confirmation_first else first_lock,
    )

    async def confirm_request() -> httpx2.Response:
        return await auth.client.post(
            f"/api/v1/test-confirm/{old}",
            headers={"Idempotency-Key": str(uuid4()), **owner.headers},
        )

    async def change_request() -> httpx2.Response:
        return await owner.put(
            {
                "city_id": str(places.perm),
                "dormitory_id": str(places.perm_dormitory),
                "faculty_id": str(places.perm_faculty),
                "course": 2,
            }
        )

    first, second = (
        (confirm_request, change_request)
        if confirmation_first
        else (change_request, confirm_request)
    )
    async with asyncio.TaskGroup() as group:
        first_result = group.create_task(first())
        await asyncio.wait_for(first_locked.wait(), timeout=10)
        second_result = group.create_task(second())
    assert first_result.result().status_code == 200, first_result.result().text
    assert second_result.result().status_code == (200 if confirmation_first else 409)
    assert await auth.db.get(Affiliation, old) is None
    new = await claim_of(auth.db, user_id, AreaKind.DORMITORY)
    assert new.dormitory_id == places.perm_dormitory
    assert new.state == AffiliationState.CLAIMED
    events = list(
        await auth.db.scalars(
            select(AuditRecord.action).where(AuditRecord.object_id == old)
        )
    )
    assert set(events) == (
        {"identity.affiliation.confirmed", "identity.affiliation.revoked"}
        if confirmation_first
        else {"identity.affiliation.revoked"}
    )


async def test_reminder_once_and_expiry_at_local_boundaries(
    auth: Auth, places: Places, engine: AsyncEngine
) -> None:
    start = datetime(2028, 8, 31, 19, tzinfo=UTC)
    end = datetime(2028, 10, 31, 19, tzinfo=UTC)
    sessions = create_session_factory(engine)
    with time_machine.travel(start - timedelta(minutes=5), tick=False) as traveller:
        account = Account(auth, await auth.login())
        assert (
            await account.put(
                {
                    "city_id": str(places.perm),
                    "dormitory_id": str(places.perm_dormitory),
                    "faculty_id": str(places.perm_faculty),
                    "course": 2,
                }
            )
        ).status_code == 200
        user_id = account_id(account)
        await confirm_areas(account)
        await confirm_areas(account)
        assert await process_due_deadlines(sessions, auth.settings) == 0
        traveller.move_to(start)
        assert (
            sum(
                await asyncio.gather(
                    *(process_due_deadlines(sessions, auth.settings) for _ in range(2))
                )
            )
            == 1
        )
        assert await process_due_deadlines(sessions, auth.settings) == 0
        traveller.move_to(end - timedelta(microseconds=1))
        assert await process_due_deadlines(sessions, auth.settings) == 0
        async with sessions() as session:
            dormitory = await claim_of(session, user_id, AreaKind.DORMITORY)
            assert dormitory.effective_state() == AffiliationState.CONFIRMED
        traveller.move_to(end)
        async with sessions() as session:
            dormitory = await claim_of(session, user_id, AreaKind.DORMITORY)
            assert dormitory.effective_state() == AffiliationState.EXPIRED
        assert await process_due_deadlines(sessions, auth.settings) == 1
        assert await process_due_deadlines(sessions, auth.settings) == 0
        async with sessions() as session:
            dormitory = await claim_of(session, user_id, AreaKind.DORMITORY)
            faculty = await claim_of(session, user_id, AreaKind.FACULTY)
            assert dormitory.state == AffiliationState.EXPIRED
            assert faculty.state == AffiliationState.CONFIRMED
            assert (
                await session.scalar(
                    select(func.count())
                    .select_from(OutboxMessage)
                    .where(OutboxMessage.payload["type"].astext == REMINDER_TYPE)
                )
                == 1
            )
        # Renewing an expired proof is allowed.
        await confirm_areas(account, AreaKind.DORMITORY)
        async with sessions() as session:
            dormitory = await claim_of(session, user_id, AreaKind.DORMITORY)
            assert dormitory.state == AffiliationState.CONFIRMED
            assert dormitory.expires_at == end.replace(year=2029)


async def test_graduation_revokes_proofs_once(owner: Account) -> None:
    await confirm_areas(owner)
    db = owner.auth.db
    user_id = account_id(owner)
    await revoke_user_affiliations(db, user_id=user_id)
    await db.rollback()
    assert (await owner.me()).json()["faculty_affiliation"] == "confirmed"
    await revoke_user_affiliations(db, user_id=user_id)
    await revoke_user_affiliations(db, user_id=user_id)
    await db.commit()
    for state in ("dormitory_affiliation", "faculty_affiliation"):
        assert (await owner.me()).json()[state] == AffiliationState.REVOKED
    records = list(
        await db.scalars(
            select(AuditRecord).where(
                AuditRecord.action == "identity.affiliation.revoked",
                AuditRecord.reason == "graduated",
            )
        )
    )
    assert len(records) == 2
    assert all(
        row.actor_id is None and row.participant_ids == [user_id] for row in records
    )


async def test_public_fields_and_states_use_same_privacy(
    owner: Account, borrower: Account, staff: Account
) -> None:
    await confirm_areas(owner)
    path = f"/api/v1/users/{account_id(owner)}"

    async def public(account: Account) -> dict[str, object]:
        response = await account.auth.client.get(path, headers=account.headers)
        assert response.status_code == 200
        result: dict[str, object] = response.json()
        return {
            key: result[key]
            for key in (
                "dormitory_id",
                "faculty_id",
                "course",
                "dormitory_affiliation",
                "faculty_affiliation",
            )
        }

    shown = await public(borrower)
    assert shown["dormitory_id"]
    assert shown["faculty_id"]
    assert shown["dormitory_affiliation"] == shown["faculty_affiliation"] == "confirmed"
    assert not any((await public(staff)).values())
    privacy = "/api/v1/me/area-privacy"
    headers = owner.headers
    denied = await owner.auth.client.put(
        privacy, headers=headers, json={"policy": "related"}
    )
    assert denied.status_code == 400
    response = await owner.auth.client.put(
        privacy,
        headers={"Idempotency-Key": str(uuid4()), **headers},
        json={"policy": "related"},
    )
    assert response.status_code == 200
    assert not any((await public(borrower)).values())
    listing = await publish(owner)
    interaction = (await reserve(borrower, listing)).json()
    assert not any((await public(borrower)).values())
    assert (await move(owner, listing, interaction, "accepted")).status_code == 200
    assert await public(borrower) == shown


async def test_scoped_draft_cannot_be_published_after_proof_is_lost(
    owner: Account,
) -> None:
    draft = await publish(owner, visibility="dormitory", draft=True)
    assert (await request(owner, "POST", f"/{draft['id']}/publish")).status_code == 403
    await confirm_areas(owner, AreaKind.DORMITORY)
    await revoke_user_affiliations(owner.auth.db, user_id=account_id(owner))
    await owner.auth.db.commit()
    response = await request(owner, "POST", f"/{draft['id']}/publish")
    assert response.status_code == 403, response.text
    await confirm_areas(owner, AreaKind.DORMITORY)
    response = await request(owner, "POST", f"/{draft['id']}/publish")
    assert response.status_code == 200, response.text
