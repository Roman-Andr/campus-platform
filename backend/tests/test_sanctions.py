"""Moderation decisions through the API, against an isolated PostgreSQL database."""

import asyncio
from datetime import datetime, timedelta
from typing import Any
from uuid import UUID, uuid4

import pytest
import time_machine
from pydantic import SecretStr
from sqlalchemy import func, select, update

from campus.core import clock
from campus.core.audit import AuditRecord
from campus.core.web import CurrentUser, api_router
from campus.modules.identity import BLOCK_ACTION, RefreshToken, Role, RoleAssignment
from campus.modules.listings import Interaction, Listing, ListingEvent, WaitlistEntry
from campus.modules.moderation import ComplaintCase
from campus.modules.moderation.sanctions import CONTENT_HIDE_ACTION
from campus.modules.realtime import centrifugo
from campus.modules.realtime.tokens import connection_token
from tests.affiliation_helpers import confirm_areas
from tests.test_identity import CENTRIFUGO_SECRET, DEVICE, Auth, refresh
from tests.test_listing_purchase import join, open_payment, publish_purchase
from tests.test_listings import (
    auth,
    borrower,
    move,
    owner,
    places,
    publish,
    request,
    reserve,
)
from tests.test_loan import deadlines, hand_over, instant, loan, new_account
from tests.test_moderation_admin import assert_problem, call, sign_in
from tests.test_profile import Account, Places
from tests.test_realtime import FakeCentrifugo, session_id

__all__ = ["auth", "borrower", "owner", "places"]

SANCTIONS = "/admin/sanctions"
BLOCK = SANCTIONS + "/accounts/"
TEMPORARY = "/moderation/content/listing/"
HIDE = SANCTIONS + "/content/listing/"
REASON = "Documented violation"


def uid(account: Account) -> UUID:
    return UUID(account.tokens["user"]["id"])


@pytest.fixture
async def moderator(auth: Auth) -> Account:
    return await sign_in(auth, "moderator@staff.example", role=Role.MODERATOR)


@pytest.fixture(autouse=True)
def long_lived_access(auth: Auth) -> None:
    auth.settings = auth.settings.model_copy(
        update={
            "access_token_ttl": timedelta(days=30),
            "panel_session_idle_timeout": timedelta(days=1),
        }
    )
    auth.app.state.settings = auth.settings


async def block_account(
    moderator: Account, target: Account, **fields: Any
) -> dict[str, Any]:
    response = await call(
        moderator, "POST", f"{BLOCK}{uid(target)}", {"reason": REASON, **fields}
    )
    assert response.status_code == 201, response.text
    return dict(response.json())


@pytest.mark.parametrize(
    ("role", "own_area", "staff_status", "scoped_status"),
    [
        (None, True, 403, 403),
        (Role.HEADMAN, False, 403, 403),
        (Role.HEADMAN, True, 403, 201),
        (Role.MODERATOR, True, 201, 403),
        (Role.ADMINISTRATOR, True, 201, 403),
    ],
)
async def test_rights_and_idempotency(  # noqa: PLR0913 - matrix and fixtures
    owner: Account,
    borrower: Account,
    places: Places,
    *,
    role: Role | None,
    own_area: bool,
    staff_status: int,
    scoped_status: int,
) -> None:
    auth = owner.auth
    actor = await sign_in(auth, "actor@university.example", role=role, places=places)
    if role == Role.HEADMAN and not own_area:
        await auth.db.execute(
            update(RoleAssignment)
            .where(RoleAssignment.user_id == uid(actor))
            .values(dormitory_id=places.perm_dormitory)
        )
        await auth.db.commit()
    await confirm_areas(owner)
    listing = await publish(owner, visibility="dormitory")
    hide = f"{TEMPORARY if role == Role.HEADMAN else HIDE}{listing['id']}/hide"
    key = str(uuid4())
    response = await call(actor, "POST", hide, {"reason": REASON}, key=key)
    expected = scoped_status if role == Role.HEADMAN else staff_status
    assert response.status_code == expected, response.text
    if expected == 201:
        replay = await call(actor, "POST", hide, {"reason": REASON}, key=key)
        assert replay.json() == response.json()
        assert replay.headers["Idempotent-Replayed"] == "true"
        changed = await call(actor, "POST", hide, {"reason": "other reason"}, key=key)
        assert_problem(changed, 422, "idempotency_key_reused")
    if role != Role.HEADMAN:
        denied = await call(
            actor, "POST", f"{TEMPORARY}{listing['id']}/hide", {"reason": REASON}
        )
        assert denied.status_code == scoped_status
    blocked = await call(actor, "POST", f"{BLOCK}{uid(borrower)}", {"reason": REASON})
    assert blocked.status_code == staff_status, blocked.text
    if scoped_status == 201:
        auth.db.expire_all()
        case = await auth.db.scalar(select(ComplaintCase))
        assert case is not None
        assert case.priority
        assert case.hidden_by_id == uid(actor)
        await auth.db.rollback()


async def test_block_revokes_devices_gates_requests_and_preserves_privacy_routes(
    owner: Account,
    moderator: Account,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    auth = owner.auth
    settings = auth.settings.model_copy(
        update={
            "centrifugo_token_hmac_secret": SecretStr(CENTRIFUGO_SECRET),
            "centrifugo_api_url": "http://centrifugo.test/api",
        }
    )
    auth.app.state.settings = settings
    realtime = FakeCentrifugo()
    monkeypatch.setattr(centrifugo, "centrifugo_client", lambda _: realtime)

    router = api_router(prefix="/api/v1")

    # Stand-ins exercise the contracts of the future identity endpoints.
    @router.get("/my-export")
    async def export_my_data(principal: CurrentUser) -> str:
        return str(principal.user_id)

    @router.delete("/my-account")
    async def delete_my_account(principal: CurrentUser) -> str:
        return str(principal.user_id)

    auth.app.include_router(router)
    issued = await call(owner, "POST", "/realtime/connection-token")
    assert issued.status_code == 200, issued.text
    connect = {"data": {"token": issued.json()["token"]}}
    proxy = await auth.client.post("/_internal/realtime/connect", json=connect)
    assert proxy.json() == {
        "result": {
            "user": str(uid(owner)),
            "expire_at": int(
                datetime.fromisoformat(issued.json()["expires_at"]).timestamp()
            ),
        }
    }
    until = clock.now() + timedelta(hours=2)
    key = str(uuid4())
    block_path = f"{BLOCK}{uid(owner)}"
    data = {"reason": REASON, "ends_at": instant(until)}
    first, repeat = await asyncio.gather(
        *(call(moderator, "POST", block_path, data, key=key) for _ in range(2))
    )
    assert first.status_code == repeat.status_code == 201
    assert first.json() == repeat.json()
    assert realtime.disconnected == [str(uid(owner))]
    assert_problem(await owner.me(), 401, "unauthorized")
    await auth.redis.flushdb()
    assert_problem(await owner.me(), 401, "unauthorized")
    assert (await auth.client.post("/_internal/realtime/connect", json=connect)).json()[
        "error"
    ]
    restricted = Account(auth, await auth.login())
    assert restricted.tokens["account_block"] == first.json()
    for method, path in (("GET", "/my-export"), ("DELETE", "/my-account")):
        allowed = await call(restricted, method, path)
        assert allowed.status_code == 200
        assert allowed.json() == str(uid(owner))
    # This session is live (privacy routes succeeded), but cannot connect.
    token, _ = connection_token(
        settings, uid(restricted), UUID(session_id(restricted.tokens))
    )
    blocked = await auth.client.post(
        "/_internal/realtime/connect", json={"data": {"token": token}}
    )
    assert blocked.json()["error"]["code"] == 103

    for method, path in (
        ("GET", "/me"),
        ("GET", "/documents"),
        ("POST", "/realtime/connection-token"),
        ("POST", "/realtime/recover"),
    ):
        denied = await call(restricted, method, path)
        assert_problem(denied, 403, "account_blocked")
        assert denied.json()["detail"] == REASON
        assert denied.json()["available_at"] == instant(until)
    appeal = await call(
        restricted,
        "POST",
        "/appeals",
        {"decision_id": first.json()["decision_id"], "reason": "Please review"},
    )
    assert appeal.status_code == 201, appeal.text
    assert (
        await call(restricted, "GET", f"/appeals/{appeal.json()['id']}")
    ).status_code == 200
    refused = await call(
        moderator,
        "POST",
        f"/admin/appeals/{appeal.json()['id']}/decision",
        {"outcome": "upheld", "reason": "Reviewed"},
    )
    assert_problem(refused, 403, "forbidden")
    with time_machine.travel(until - timedelta(microseconds=1), tick=False):
        assert_problem(await restricted.me(), 403, "account_blocked")
    with time_machine.travel(until, tick=False):
        assert (await restricted.me()).status_code == 200
    auth.db.expire_all()
    count = await auth.db.scalar(
        select(func.count(AuditRecord.id)).where(AuditRecord.action == BLOCK_ACTION)
    )
    assert count == 1


async def test_block_signal_rechecks_current_status_without_rotating(
    owner: Account, moderator: Account
) -> None:
    auth = owner.auth
    until = clock.now() + timedelta(hours=2)
    await block_account(moderator, owner, ends_at=instant(until))
    data = {"refresh_token": owner.tokens["refresh_token"], "device_id": DEVICE}
    key = {"Idempotency-Key": str(uuid4())}
    for _ in range(2):
        signal = await auth.post("/token/refresh", data, **key)
        assert_problem(signal, 403, "account_blocked")
        assert signal.headers["cache-control"] == "no-store"
        assert signal.json()["detail"] == REASON
        assert signal.json()["available_at"] == instant(until)
        assert "access_token" not in signal.json()
        assert "refresh_token" not in signal.json()
    tokens = (
        await auth.db.scalars(
            select(RefreshToken).where(
                RefreshToken.session_id == UUID(session_id(owner.tokens))
            )
        )
    ).all()
    assert len(tokens) == 1
    assert tokens[0].used_at is None
    await auth.db.rollback()
    assert_problem(await call(owner, "POST", "/auth/sign-out"), 401, "unauthorized")
    with time_machine.travel(until, tick=False):
        expired = await auth.post("/token/refresh", data, **key)
        assert_problem(expired, 401, "refresh_token_invalid")
        assert_problem(await owner.me(), 401, "unauthorized")


async def test_block_reason_requires_its_own_current_device_credential(
    owner: Account, borrower: Account, moderator: Account
) -> None:
    auth = owner.auth
    other_device = str(uuid4())
    signed_out = Account(auth, await auth.login(device_id=other_device))
    assert (await call(signed_out, "POST", "/auth/sign-out")).status_code == 204
    original = {"refresh_token": owner.tokens["refresh_token"], "device_id": DEVICE}
    key = {"Idempotency-Key": str(uuid4())}
    rotated = await auth.post("/token/refresh", original, **key)
    assert rotated.status_code == 200, rotated.text
    current = rotated.json()["refresh_token"]

    await block_account(moderator, owner)
    for token, device_id in (
        (original["refresh_token"], DEVICE),
        (current, other_device),
        (signed_out.tokens["refresh_token"], other_device),
        ("unknown", DEVICE),
    ):
        denied = await refresh(auth, token, device_id)
        assert_problem(denied, 401, "refresh_token_invalid")
        assert "detail" not in denied.json()
        assert "available_at" not in denied.json()
    assert_problem(
        await auth.post("/token/refresh", original, **key), 401, "unauthorized"
    )
    other_account = await refresh(auth, borrower.tokens["refresh_token"])
    assert other_account.status_code == 200, other_account.text
    assert other_account.json()["account_block"] is None
    signal = await refresh(auth, current)
    assert_problem(signal, 403, "account_blocked")
    assert signal.json()["detail"] == REASON
    assert "available_at" not in signal.json()
    with time_machine.travel(clock.now() + auth.settings.refresh_token_ttl, tick=False):
        assert_problem(await refresh(auth, current), 401, "refresh_token_invalid")


async def test_refresh_racing_block_never_leaves_live_credentials(
    owner: Account, moderator: Account
) -> None:
    auth = owner.auth
    result, _ = await asyncio.gather(
        refresh(auth, owner.tokens["refresh_token"]), block_account(moderator, owner)
    )
    if result.status_code == 200:
        # Rotation won the session lock; the block must revoke its descendant.
        owner = Account(auth, result.json())
    else:
        assert_problem(result, 403, "account_blocked")
    assert_problem(await owner.me(), 401, "unauthorized")
    assert_problem(
        await refresh(auth, owner.tokens["refresh_token"]), 403, "account_blocked"
    )


async def test_indefinite_block_and_own_case(
    owner: Account, moderator: Account
) -> None:
    result = await block_account(moderator, moderator)
    assert result["ends_at"] is None
    auth = owner.auth
    auth.db.expire_all()
    audit = await auth.db.get(AuditRecord, UUID(result["decision_id"]))
    assert audit is not None
    assert audit.own_case
    await auth.db.rollback()
    account = Account(auth, await auth.login(email="moderator@staff.example"))
    with time_machine.travel(clock.now() + timedelta(days=10), tick=False):
        assert_problem(await account.me(), 403, "account_blocked")
    appeal = await call(
        account,
        "POST",
        "/appeals",
        {"decision_id": result["decision_id"], "reason": "Review"},
    )
    reviewer = await sign_in(auth, "reviewer@staff.example", role=Role.ADMINISTRATOR)
    decision = await call(
        reviewer,
        "POST",
        f"/admin/appeals/{appeal.json()['id']}/decision",
        {"outcome": "upheld", "reason": "Reversed"},
    )
    assert decision.status_code == 200, decision.text
    assert (await account.me()).status_code == 200
    assert_problem(
        await refresh(auth, moderator.tokens["refresh_token"]),
        401,
        "refresh_token_invalid",
    )
    await block_account(reviewer, moderator)
    assert_problem(
        await refresh(auth, moderator.tokens["refresh_token"]),
        401,
        "refresh_token_invalid",
    )


async def test_block_cancels_and_advances_queue_once(
    owner: Account,
    borrower: Account,
    places: Places,
    moderator: Account,
) -> None:
    listing = await publish(owner)
    reservation = await reserve(borrower, listing)
    assert reservation.status_code == 201, reservation.text
    interaction = reservation.json()
    assert (await move(owner, listing, interaction, "accepted")).status_code == 200
    next_user = await new_account(owner.auth, places, "next@university.example")
    queue = await request(next_user, "POST", f"/{listing['id']}/waitlist")
    assert queue.status_code == 201, queue.text
    results = await asyncio.gather(
        block_account(moderator, borrower),
        move(borrower, listing, interaction, "cancelled"),
        reserve(next_user, listing),
    )
    assert results[1].status_code in (200, 401, 403)
    assert results[2].status_code in (409, 201)
    db = owner.auth.db
    db.expire_all()
    row = await db.get(Interaction, UUID(interaction["id"]))
    assert row is not None
    assert row.status == "cancelled"
    assert not row.late_cancelled
    offered = await db.get(WaitlistEntry, UUID(queue.json()["id"]))
    assert offered is not None
    assert offered.status == "offered"
    offers = await db.scalar(
        select(func.count(ListingEvent.id)).where(
            ListingEvent.listing_id == UUID(listing["id"]),
            ListingEvent.action == "offered",
        )
    )
    assert offers == 1


async def test_paid_purchase_and_issued_loan_are_preserved(
    owner: Account,
    borrower: Account,
    moderator: Account,
) -> None:
    listing, loan_interaction = await loan(owner, borrower)
    response = await hand_over(owner, borrower, listing, loan_interaction)
    assert response.status_code == 200, response.text
    deadline = clock.now() + timedelta(hours=2)
    purchase = await publish_purchase(
        owner, min_units=1, collection_deadline=instant(deadline)
    )
    share = await join(borrower, purchase, 1)
    assert share.status_code == 201, share.text
    with time_machine.travel(deadline + timedelta(seconds=1), tick=False):
        await deadlines(owner)
        pickup = await open_payment(owner, purchase, deadline + timedelta(days=2))
        assert pickup.status_code == 200, pickup.text
        payment = await request(
            borrower, "POST", f"/{purchase['id']}/shares/me/payment/claims"
        )
        assert payment.status_code == 201
        block = await block_account(moderator, owner)
        manual = await call(
            moderator, "GET", f"{SANCTIONS}/{block['decision_id']}/obligations"
        )
        assert manual.status_code == 200, manual.text
        assert {
            (item["listing_id"], item["interaction_id"], item["kind"])
            for item in manual.json()
        } == {
            (listing["id"], loan_interaction["id"], "issued_loan"),
            (purchase["id"], None, "paid_purchase"),
        }
    db = owner.auth.db
    db.expire_all()
    loan_row = await db.get(Interaction, UUID(loan_interaction["id"]))
    assert loan_row is not None
    assert loan_row.stage == "issued"
    assert loan_row.return_due_at
    purchase_row = await db.get(Listing, UUID(purchase["id"]))
    assert purchase_row is not None
    assert purchase_row.status == "hidden"
    assert purchase_row.purchase_stage == "fixed"
    assert purchase_row.purchase_taken_units == 1
    assert (
        await db.scalar(
            select(func.count(AuditRecord.id)).where(
                AuditRecord.action == CONTENT_HIDE_ACTION
            )
        )
        == 0
    )


async def test_unpaid_purchase_is_closed_neutrally(
    owner: Account, borrower: Account, moderator: Account
) -> None:
    purchase = await publish_purchase(owner, min_units=1)
    share = await join(borrower, purchase, 1)
    assert share.status_code == 201, share.text
    rejected = await call(
        moderator,
        "POST",
        f"{BLOCK}{uid(owner)}",
        {"reason": REASON, "ends_at": instant(clock.now())},
    )
    assert_problem(rejected, 422, "account_block_end_invalid")
    block = await block_account(moderator, owner)
    second = await call(moderator, "POST", f"{BLOCK}{uid(owner)}", {"reason": REASON})
    assert_problem(second, 409, "account_already_blocked")
    manual = await call(
        moderator, "GET", f"{SANCTIONS}/{block['decision_id']}/obligations"
    )
    assert manual.json() == []
    db = owner.auth.db
    row = await db.scalar(
        select(Interaction).where(Interaction.listing_id == UUID(purchase["id"]))
    )
    assert row is not None
    assert row.status == "cancelled"
    assert row.cancelled_by == "system"
    assert not row.late_cancelled
    listing = await db.get(Listing, UUID(purchase["id"]), populate_existing=True)
    assert listing is not None
    assert listing.status == "hidden"
    assert listing.purchase_stage == "cancelled"
    assert listing.purchase_taken_units == 0


async def test_content_appeal_restores_listing_and_keeps_history(
    owner: Account, borrower: Account, moderator: Account
) -> None:
    listing = await publish(owner)
    reservation = await reserve(borrower, listing)
    assert reservation.status_code == 201
    assert (
        await move(owner, listing, reservation.json(), "accepted")
    ).status_code == 200
    response = await call(
        moderator, "POST", f"{HIDE}{listing['id']}/hide", {"reason": REASON}
    )
    assert response.status_code == 201, response.text
    appeal = await call(
        owner,
        "POST",
        "/appeals",
        {"decision_id": response.json()["decision_id"], "reason": "Please review"},
    )
    assert appeal.status_code == 201, appeal.text
    reviewer = await sign_in(
        owner.auth, "reviewer@staff.example", role=Role.ADMINISTRATOR
    )
    decision = await call(
        reviewer,
        "POST",
        f"/admin/appeals/{appeal.json()['id']}/decision",
        {"outcome": "upheld", "reason": "Reversed"},
    )
    assert decision.status_code == 200, decision.text
    db = owner.auth.db
    saved_listing = await db.get(Listing, UUID(listing["id"]), populate_existing=True)
    assert saved_listing is not None
    assert saved_listing.status == "active"
    assert saved_listing.description == listing["description"]
    interaction = await db.get(Interaction, UUID(reservation.json()["id"]))
    assert interaction is not None
    assert interaction.status == "cancelled"
    assert interaction.cancelled_by == "system"
    assert not interaction.late_cancelled
