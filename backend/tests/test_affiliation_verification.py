"""Signed proofs, permission matrix and appeals over HTTP on PostgreSQL."""

import asyncio
import json
from datetime import timedelta
from typing import Any
from uuid import UUID, uuid4

import httpx2
import pytest
import time_machine
from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncEngine

from campus.core import clock
from campus.core.audit import AuditRecord
from campus.core.config import ClientPlatform
from campus.modules.identity import (
    Affiliation,
    AreaKind,
    Role,
    RoleAssignment,
    Session,
    User,
)
from campus.modules.reputation import base64url_decode, base64url_encode
from tests.affiliation_helpers import account_id, confirm_areas
from tests.panel import open_panel, session_id
from tests.test_affiliations import claim_of
from tests.test_listings import auth, borrower, owner, places, staff
from tests.test_notifications import drain, feed, realtime
from tests.test_profile import Account, Places, moscow_profile
from tests.test_qr import Signer, register_key, set_settings

__all__ = ["auth", "borrower", "owner", "places", "realtime", "staff"]

ROOT = "/api/v1"
AFFILIATIONS = "/affiliations"
APPEALS = "/appeals"
DOCUMENT = {"document_type": "student_id"}
REASON = {"reason": "No longer a resident"}


async def get(account: Account, path: str) -> httpx2.Response:
    return await account.auth.client.get(ROOT + path, headers=account.headers)


async def post(
    account: Account, path: str, body: dict[str, Any], key: str | None = None
) -> httpx2.Response:
    return await account.auth.client.post(
        ROOT + path,
        json=body,
        headers={"Idempotency-Key": key or str(uuid4()), **account.headers},
    )


def panel_claim(account: Account, claim_id: UUID) -> str:
    return f"/admin/users/{account_id(account)}/affiliations/{claim_id}"


def headman_revoke(account: Account, claim_id: UUID) -> str:
    return f"{AFFILIATIONS}/users/{account_id(account)}/{claim_id}/revoke"


def problem(response: httpx2.Response, status: int, code: str | None = None) -> None:
    assert response.status_code == status, response.text
    assert response.headers["content-type"] == "application/problem+json"
    if code:
        assert response.json()["code"] == code


async def assign(
    account: Account,
    role: Role,
    kind: AreaKind | None = None,
    area_id: UUID | None = None,
) -> None:
    db = account.auth.db
    scope = {f"{kind}_id": area_id} if kind else {}
    db.add(RoleAssignment(user_id=account_id(account), role=role, **scope))
    await db.commit()


@pytest.fixture
async def signer(owner: Account) -> Signer:
    signer = Signer.generate()
    response = await register_key(owner, signer)
    assert response.status_code in (200, 201), response.text
    return signer


async def signed_code(
    owner: Account, signer: Signer, kind: AreaKind = AreaKind.DORMITORY
) -> dict[str, str]:
    response = await get(owner, f"{AFFILIATIONS}/me/{kind}/code")
    assert response.status_code == 200, response.text
    encoded = response.json()["payload"]
    return {
        "payload": encoded,
        "signature": base64url_encode(signer.private.sign(base64url_decode(encoded))),
    }


async def grant_headman(
    account: Account, places: Places, kind: AreaKind, *, own_area: bool = True
) -> None:
    if not own_area:
        response = await account.put(
            {
                "city_id": str(places.perm),
                "dormitory_id": str(places.perm_dormitory),
                "faculty_id": str(places.perm_faculty),
                "course": 2,
            }
        )
        assert response.status_code == 200
    await confirm_areas(account, kind)
    claim = await claim_of(account.auth.db, account_id(account), kind)
    await assign(account, Role.HEADMAN, kind, claim.area_id)


@pytest.mark.parametrize(
    ("role", "kind", "allowed"),
    [
        ("headman_own", AreaKind.DORMITORY, True),
        ("headman_own", AreaKind.FACULTY, True),
        ("headman_other", AreaKind.DORMITORY, False),
        ("headman_other", AreaKind.FACULTY, False),
        ("moderator", AreaKind.DORMITORY, False),
        ("administrator", AreaKind.DORMITORY, True),
        ("student", AreaKind.DORMITORY, False),
        ("employee", AreaKind.DORMITORY, False),
        ("alumni", AreaKind.DORMITORY, False),
    ],
)
async def test_confirmation_and_revocation_role_matrix(  # noqa: PLR0913, PLR0917
    owner: Account,
    borrower: Account,
    staff: Account,
    places: Places,
    signer: Signer,
    role: str,
    kind: AreaKind,
    allowed: bool,
) -> None:
    actor = staff if role == "employee" else borrower
    db = owner.auth.db
    claim = await claim_of(db, account_id(owner), kind)
    if role.startswith("headman_"):
        await grant_headman(actor, places, kind, own_area=role == "headman_own")
    elif role in ("moderator", "administrator"):
        await assign(actor, Role(role))
        await open_panel(db, actor.tokens)
    elif role == "alumni":
        await db.execute(
            update(User)
            .where(User.id == account_id(actor))
            .values(account_type="alumni")
        )
        await db.commit()

    signed = await signed_code(owner, signer, kind)
    panel_path = panel_claim(owner, claim.id)
    if role == "administrator":
        problem(await post(actor, f"{AFFILIATIONS}/confirm", signed), 403, "forbidden")
        confirmed = await post(actor, panel_path + "/confirm", DOCUMENT)
        revoke_path = panel_path + "/revoke"
    else:
        for action, body in (("confirm", DOCUMENT), ("revoke", REASON)):
            problem(await post(actor, f"{panel_path}/{action}", body), 403, "forbidden")
        confirmed = await post(actor, f"{AFFILIATIONS}/confirm", signed)
        revoke_path = headman_revoke(owner, claim.id)

    if allowed:
        assert confirmed.status_code == 200, confirmed.text
        assert confirmed.json()["state"] == "confirmed"
    else:
        problem(confirmed, 403, "forbidden")
        await confirm_areas(owner, kind)

    revoked = await post(actor, revoke_path, REASON)
    if allowed:
        assert revoked.status_code == 200, revoked.text
        assert revoked.json()["state"] == "revoked"
    else:
        problem(revoked, 403, "forbidden")
        assert (await owner.me()).json()[f"{kind}_affiliation"] == "confirmed"


async def test_preview_and_parallel_confirmation(
    owner: Account, borrower: Account, places: Places, signer: Signer
) -> None:
    await grant_headman(borrower, places, AreaKind.DORMITORY)
    signed = await signed_code(owner, signer)

    card = await post(borrower, f"{AFFILIATIONS}/scan", signed)
    assert card.status_code == 200, card.text
    assert card.headers["cache-control"] == "private, no-store"
    assert card.json() == {
        "area_id": str(places.dubki),
        "claim_id": card.json()["claim_id"],
        "kind": "dormitory",
        "state": "claimed",
        "user_id": str(account_id(owner)),
        "first_name": owner.tokens["user"]["first_name"],
        "last_name": owner.tokens["user"]["last_name"],
        "photo": None,
    }
    assert (await owner.me()).json()["dormitory_affiliation"] == "claimed"
    claims_path = f"{AFFILIATIONS}/users/{account_id(owner)}"
    assert (await get(borrower, claims_path)).json() == []

    path = f"{AFFILIATIONS}/confirm"
    keys = [str(uuid4()), str(uuid4())]
    results = await asyncio.gather(*(post(borrower, path, signed, key) for key in keys))
    assert sorted(result.status_code for result in results) == [200, 409]
    winner = next(i for i, result in enumerate(results) if result.status_code == 200)
    problem(results[1 - winner], 409, "qr_nonce_reused")
    replay = await post(borrower, path, signed, keys[winner])
    assert replay.json() == results[winner].json()
    assert replay.headers["idempotent-replayed"] == "true"
    problem(
        await post(borrower, f"{AFFILIATIONS}/scan", signed), 409, "qr_nonce_reused"
    )

    db = owner.auth.db
    records = (
        await db.scalars(
            select(AuditRecord).where(
                AuditRecord.action == "identity.affiliation.confirmed",
                AuditRecord.object_id == UUID(card.json()["claim_id"]),
            )
        )
    ).all()
    assert len(records) == 1
    assert records[0].actor_id == account_id(borrower)
    assert records[0].after is not None
    assert records[0].after["channel"] == "headman"
    assert records[0].occurred_at is not None


@pytest.mark.parametrize(
    ("scenario", "status", "code"),
    [
        ("expired", 409, "qr_expired"),
        ("future", 409, "qr_not_yet_valid"),
        ("signature", 422, "qr_signature_invalid"),
        ("foreign_key", 403, "qr_key_invalid"),
        ("scope", 409, "affiliation_changed"),
        ("claim_replaced", 409, "affiliation_changed"),
        ("revoked_device_key", 403, "qr_key_invalid"),
        ("malformed", 422, "qr_payload_invalid"),
    ],
)
async def test_reject_invalid_signed_code(  # noqa: PLR0913, PLR0917
    owner: Account,
    borrower: Account,
    places: Places,
    signer: Signer,
    scenario: str,
    status: int,
    code: str,
) -> None:
    await grant_headman(borrower, places, AreaKind.DORMITORY)
    set_settings(owner, affiliation_code_ttl=timedelta(seconds=2))
    now = clock.now()
    with time_machine.travel(now, tick=False) as time:
        signed = await signed_code(owner, signer)
        if scenario == "expired":
            time.shift(timedelta(seconds=2, microseconds=1))
        elif scenario == "future":
            time.shift(timedelta(microseconds=-1))
        elif scenario == "signature":
            other = Signer.generate()
            signed["signature"] = base64url_encode(
                other.private.sign(base64url_decode(signed["payload"]))
            )
        elif scenario == "foreign_key":
            other = Signer.generate()
            assert (await register_key(borrower, other)).status_code in (200, 201)
            document = json.loads(base64url_decode(signed["payload"]))
            document["key_id"] = str(other.key_id)
            raw = json.dumps(document).encode()
            signed = {
                "payload": base64url_encode(raw),
                "signature": base64url_encode(other.private.sign(raw)),
            }
        elif scenario == "scope":
            document = json.loads(base64url_decode(signed["payload"]))
            document["area_id"] = str(places.perm_dormitory)
            raw = json.dumps(document).encode()
            signed = {
                "payload": base64url_encode(raw),
                "signature": base64url_encode(signer.private.sign(raw)),
            }
        elif scenario == "claim_replaced":
            assert (
                await owner.put(moscow_profile(places, dormitory_id=None))
            ).status_code == 200
            assert (await owner.put(moscow_profile(places))).status_code == 200
        elif scenario == "revoked_device_key":
            assert (await register_key(owner, Signer.generate())).status_code in (
                200,
                201,
            )
        elif scenario == "malformed":
            signed["payload"] = "malformed:payload"

        problem(await post(borrower, f"{AFFILIATIONS}/scan", signed), status, code)
        problem(await post(borrower, f"{AFFILIATIONS}/confirm", signed), status, code)
        assert (await owner.me()).json()["dormitory_affiliation"] == "claimed"


async def test_admin_fallback_and_document_audit(
    owner: Account, borrower: Account, staff: Account, places: Places
) -> None:
    await grant_headman(borrower, places, AreaKind.DORMITORY)
    await assign(staff, Role.ADMINISTRATOR)
    db = owner.auth.db
    claim = await claim_of(db, account_id(owner), AreaKind.DORMITORY)
    path = panel_claim(owner, claim.id)
    problem(
        await post(staff, path + "/confirm", DOCUMENT), 403, "panel_session_required"
    )
    await db.execute(
        update(Session)
        .where(Session.id == session_id(staff.tokens))
        .values(platform=ClientPlatform.ADMIN)
    )
    await db.commit()
    problem(
        await post(staff, path + "/confirm", DOCUMENT), 403, "second_factor_required"
    )
    await open_panel(db, staff.tokens)
    panel = await get(staff, path.rsplit("/", 1)[0])
    assert panel.status_code == 200
    assert str(claim.id) in {row["claim_id"] for row in panel.json()}
    problem(
        await post(staff, path + "/confirm", DOCUMENT),
        409,
        "affiliation_headman_available",
    )
    problem(
        await post(staff, path + "/confirm", {**DOCUMENT, "document_number": "123456"}),
        422,
        "validation_failed",
    )
    assert (
        await borrower.put(moscow_profile(places, dormitory_id=None))
    ).status_code == 200
    assert (await post(staff, path + "/confirm", DOCUMENT)).status_code == 200
    problem(
        await post(staff, path + "/confirm", DOCUMENT),
        409,
        "affiliation_state_conflict",
    )
    entry = await db.scalar(
        select(AuditRecord).where(
            AuditRecord.action == "identity.affiliation.confirmed",
            AuditRecord.object_id == claim.id,
        )
    )
    assert entry is not None
    assert entry.actor_id == account_id(staff)
    assert entry.after is not None
    assert entry.after["channel"] == "administrator"
    assert entry.details == DOCUMENT


@pytest.mark.parametrize("outcome", ["upheld", "dismissed"])
async def test_revocation_inbox_and_appeal(  # noqa: PLR0913, PLR0917, PLR0915
    owner: Account,
    borrower: Account,
    staff: Account,
    places: Places,
    engine: AsyncEngine,
    realtime: list[Any],
    outcome: str,
) -> None:
    await assign(borrower, Role.ADMINISTRATOR)
    await assign(staff, Role.MODERATOR)
    db = owner.auth.db
    await open_panel(db, borrower.tokens)
    await open_panel(db, staff.tokens)
    await confirm_areas(owner)
    claim = await claim_of(db, account_id(owner), AreaKind.DORMITORY)
    path = panel_claim(owner, claim.id) + "/revoke"
    for body in ({}, {"reason": "  "}):
        problem(await post(borrower, path, body), 422, "validation_failed")

    key = str(uuid4())
    revoked = await post(borrower, path, REASON, key)
    assert revoked.status_code == 200, revoked.text
    replay = await post(borrower, path, REASON, key)
    assert replay.json() == revoked.json()
    assert replay.headers["idempotent-replayed"] == "true"
    problem(await post(borrower, path, REASON), 409, "affiliation_state_conflict")
    problem(
        await post(borrower, panel_claim(owner, claim.id) + "/confirm", DOCUMENT), 409
    )
    decision_id = revoked.json()["decision_id"]
    record = await db.get(AuditRecord, UUID(decision_id))
    assert record is not None
    assert record.reason == REASON["reason"]
    assert record.actor_id == account_id(borrower)
    assert record.details == {"channel": "administrator"}

    await drain(engine, owner.auth)
    notifications = (await feed(owner))["items"]
    related = [
        item for item in notifications if item["type"] == "identity.affiliation_revoked"
    ]
    assert len(related) == 1
    assert related[0]["params"]["decision_id"] == decision_id
    assert realtime

    data = {"decision_id": decision_id, "reason": "I still live there"}
    problem(await post(staff, APPEALS, data), 404, "not_found")
    first, second = await asyncio.gather(
        post(owner, APPEALS, data), post(owner, APPEALS, data)
    )
    assert sorted((first.status_code, second.status_code)) == [201, 409]
    accepted, duplicate = (
        (first, second) if first.status_code == 201 else (second, first)
    )
    problem(duplicate, 409, "appeal_exists")
    appeal_id = accepted.json()["id"]
    assert (await get(owner, f"{APPEALS}/{appeal_id}")).json()["outcome"] is None
    assert (await get(staff, "/admin/appeals")).json()["items"][0]["id"] == appeal_id
    panel = await get(staff, f"/admin/appeals/{appeal_id}")
    assert panel.status_code == 200
    assert panel.json()["source_reason"] == REASON["reason"]
    review = {"outcome": outcome, "reason": "Checked the evidence"}
    review_path = f"/admin/appeals/{appeal_id}/decision"
    problem(await post(owner, review_path, review), 403, "forbidden")
    problem(await post(borrower, review_path, review), 403, "forbidden")
    resolved = await post(staff, review_path, review)
    assert resolved.status_code == 200, resolved.text
    assert resolved.json()["outcome"] == outcome
    problem(await post(staff, review_path, review), 409, "appeal_decided")
    expected = "confirmed" if outcome == "upheld" else "revoked"
    assert (await owner.me()).json()["dormitory_affiliation"] == expected

    # A subsequent claim in the same area has a new lifecycle and proof.
    assert (
        await owner.put(moscow_profile(places, dormitory_id=None))
    ).status_code == 200
    assert (await owner.put(moscow_profile(places))).status_code == 200
    db.expire_all()
    current = await claim_of(db, account_id(owner), AreaKind.DORMITORY)
    assert current.id != UUID(revoked.json()["claim_id"])
    assert await db.get(Affiliation, UUID(revoked.json()["claim_id"])) is None


async def test_stale_appeal_cannot_restore_replacement_claim(
    owner: Account, borrower: Account, staff: Account, places: Places
) -> None:
    await assign(borrower, Role.ADMINISTRATOR)
    await assign(staff, Role.ADMINISTRATOR)
    await open_panel(owner.auth.db, borrower.tokens)
    await open_panel(owner.auth.db, staff.tokens)
    await confirm_areas(owner, AreaKind.DORMITORY)
    claim = await claim_of(owner.auth.db, account_id(owner), AreaKind.DORMITORY)
    revoked = await post(borrower, panel_claim(owner, claim.id) + "/revoke", REASON)
    assert revoked.status_code == 200, revoked.text
    appeal = await post(
        owner,
        APPEALS,
        {"decision_id": revoked.json()["decision_id"], "reason": "Please review"},
    )
    assert appeal.status_code == 201, appeal.text

    assert (
        await owner.put(moscow_profile(places, dormitory_id=None))
    ).status_code == 200
    assert (await owner.put(moscow_profile(places))).status_code == 200
    decision = f"/admin/appeals/{appeal.json()['id']}/decision"
    problem(
        await post(staff, decision, {"outcome": "upheld", "reason": "Checked"}),
        409,
        "affiliation_changed",
    )
    result = await post(
        staff, decision, {"outcome": "dismissed", "reason": "Claim changed"}
    )
    assert result.status_code == 200, result.text
    assert (await owner.me()).json()["dormitory_affiliation"] == "claimed"


def roster_path(kind: AreaKind, area_id: UUID) -> str:
    return f"{AFFILIATIONS}/{kind}/{area_id}/members"


@pytest.mark.parametrize(
    ("role", "kind", "allowed"),
    [
        ("headman_own", AreaKind.DORMITORY, True),
        ("headman_own", AreaKind.FACULTY, True),
        ("headman_other", AreaKind.DORMITORY, False),
        ("headman_other", AreaKind.FACULTY, False),
        ("headman_unconfirmed", AreaKind.DORMITORY, False),
        ("headman_expired", AreaKind.DORMITORY, False),
        ("moderator", AreaKind.DORMITORY, False),
        ("administrator", AreaKind.DORMITORY, False),
        ("student", AreaKind.DORMITORY, False),
        ("employee", AreaKind.DORMITORY, False),
        ("employee_headman", AreaKind.FACULTY, False),
        ("alumni", AreaKind.DORMITORY, False),
        ("alumni_headman", AreaKind.DORMITORY, False),
    ],
)
async def test_member_roster_permission_matrix(  # noqa: PLR0913, PLR0917
    owner: Account,
    borrower: Account,
    staff: Account,
    places: Places,
    role: str,
    kind: AreaKind,
    allowed: bool,
) -> None:
    await confirm_areas(owner, kind)
    db = owner.auth.db
    claim = await claim_of(db, account_id(owner), kind)
    actor = staff if role in ("employee", "employee_headman") else borrower
    if role in ("headman_own", "headman_other", "headman_expired"):
        await grant_headman(actor, places, kind, own_area=role != "headman_other")
        if role == "headman_expired":
            await expire_proof(actor)
    elif role == "headman_unconfirmed":
        await assign(actor, Role.HEADMAN, kind, claim.area_id)
    elif role in ("moderator", "administrator"):
        await assign(actor, Role(role))
    elif role == "employee_headman":
        await grant_headman(actor, places, kind)
    elif role in ("alumni", "alumni_headman"):
        if role == "alumni_headman":
            await grant_headman(actor, places, kind)
        await db.execute(
            update(User)
            .where(User.id == account_id(actor))
            .values(account_type="alumni")
        )
        await db.commit()

    response = await get(actor, roster_path(kind, claim.area_id))
    if allowed:
        assert response.status_code == 200, response.text
        assert response.headers["Cache-Control"] == "private, no-store"
        assert {item["id"] for item in response.json()["items"]} == {
            str(account_id(owner)),
            str(account_id(actor)),
        }
    else:
        problem(response, 403, "forbidden")


async def expire_proof(account: Account) -> None:
    db = account.auth.db
    await db.execute(
        update(Affiliation)
        .where(
            Affiliation.user_id == account_id(account),
            Affiliation.kind == AreaKind.DORMITORY,
        )
        .values(expires_at=clock.now() - timedelta(seconds=1))
    )
    await db.commit()


async def test_member_roster_pages_exclude_expired_revoked_and_other_claims(
    owner: Account, borrower: Account, places: Places
) -> None:
    kind = AreaKind.DORMITORY
    db = owner.auth.db
    await grant_headman(borrower, places, kind)
    await confirm_areas(owner, kind)

    accounts = {}
    for state in ("expired", "revoked", "claimed", "other"):
        account = Account(
            owner.auth, await owner.auth.login(email=f"{state}@university.example")
        )
        if state == "other":
            await grant_headman(account, places, kind, own_area=False)
        else:
            assert (await account.put(moscow_profile(places))).status_code == 200
            if state != "claimed":
                await confirm_areas(account, kind)
        accounts[state] = account

    await expire_proof(accounts["expired"])
    revoked = accounts["revoked"]
    revoked_claim = await claim_of(db, account_id(revoked), kind)
    response = await post(borrower, headman_revoke(revoked, revoked_claim.id), REASON)
    assert response.status_code == 200, response.text

    path = roster_path(kind, places.dubki)
    response = await get(borrower, f"{path}?size=1")
    assert response.status_code == 200, response.text
    first = response.json()
    cursor = first["next_page"]
    assert cursor is not None
    response = await get(borrower, f"{path}?size=1&cursor={cursor}")
    assert response.status_code == 200, response.text
    second = response.json()
    assert second["next_page"] is None
    rows = [*first["items"], *second["items"]]
    assert len(rows) == 2
    assert {row["id"] for row in rows} == {
        str(account_id(owner)),
        str(account_id(borrower)),
    }
    assert all(set(row) == {"id", "first_name", "last_name"} for row in rows)

    other = accounts["other"]
    other_claim = await claim_of(db, account_id(other), kind)
    other_path = roster_path(kind, other_claim.area_id)
    problem(
        await get(other, f"{other_path}?size=1&cursor={cursor}"),
        400,
        "invalid_cursor",
    )
