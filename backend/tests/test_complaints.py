"""Complaints and weighted hiding on PostgreSQL (#91).

Covered: the weight formula and threshold from the configuration, the
headman's own area, the repeat policy, parallel complaints, the rate limit
with controlled time, the access check of every target, the immutable
message snapshot, the reversible hold that keeps interactions, the author's
reasons, the queue order, the decision with the complainants' standing and
the idempotency and Problem Details contracts.
"""

import asyncio
from datetime import timedelta
from decimal import Decimal
from typing import Any
from uuid import UUID, uuid4

import httpx2
import pytest
import time_machine
from sqlalchemy import func, select

from campus.core import clock
from campus.core.audit import AuditRecord
from campus.core.config import Settings
from campus.core.outbox import OutboxMessage
from campus.modules.chat import ChatMessageSnapshot
from campus.modules.identity import DocumentKind, DocumentVersion, Role
from campus.modules.listings import Interaction, InteractionStatus, Listing
from campus.modules.moderation import (
    Complaint,
    ComplaintCase,
    ComplaintReason,
    ReporterStanding,
    reporter_weight,
)
from campus.modules.reputation import Review
from tests.affiliation_helpers import confirm_areas
from tests.test_chat import create_chat, send_message
from tests.test_chat_message_admin import edit
from tests.test_disputes import administrator, grant, moderator, new_student
from tests.test_identity import Auth
from tests.test_listings import (
    auth,
    borrower,
    owner,
    places,
    publish,
    request,
    reserve,
    staff,
)
from tests.test_profile import Account, Places, moscow_profile
from tests.test_qr import user_id
from tests.test_reviews import completed, review, state

__all__ = [
    "administrator",
    "auth",
    "borrower",
    "moderator",
    "owner",
    "places",
    "staff",
]

API = "/api/v1"
COMPLAINTS = f"{API}/complaints"
ADMIN = f"{API}/admin/complaint-cases"


@pytest.fixture(autouse=True)
def long_lived_access(auth: Auth) -> None:
    """Keep access tokens and web panel sessions valid while tests move
    time by days; the panel session limits are tested in
    test_second_factor."""
    auth.settings = auth.settings.model_copy(
        update={
            "access_token_ttl": timedelta(days=365),
            "panel_session_ttl": timedelta(days=365),
            "panel_session_idle_timeout": timedelta(days=365),
        }
    )
    auth.app.state.settings = auth.settings


def configure(auth: Auth, **values: Any) -> None:
    auth.settings = auth.settings.model_copy(update=values)
    auth.app.state.settings = auth.settings


@pytest.fixture
async def reason(auth: Auth) -> str:
    return await add_reason(auth, "spam")


async def add_reason(auth: Auth, code: str, *, active: bool = True) -> str:
    db = auth.db
    await db.rollback()
    rules = await db.scalar(
        select(DocumentVersion)
        .where(DocumentVersion.kind == DocumentKind.RULES)
        .order_by(DocumentVersion.version.desc())
        .limit(1)
    )
    assert rules is not None
    row = ComplaintReason(
        code=code,
        name_ru=f"Причина {code}",
        name_en=f"Reason {code}",
        rules_document_id=rules.id,
        rules_clause="2.1",
        active=active,
    )
    db.add(row)
    await db.commit()
    return str(row.id)


async def call(
    account: Account,
    method: str,
    path: str,
    data: dict[str, Any] | None = None,
    key: str | None = None,
) -> httpx2.Response:
    return await account.auth.client.request(
        method,
        path,
        json=data,
        headers={"Idempotency-Key": key or str(uuid4()), **account.headers},
    )


async def complain(
    account: Account,
    target_type: str,
    target_id: Any,
    reason_id: str,
    key: str | None = None,
    **extra: Any,
) -> httpx2.Response:
    return await call(
        account,
        "POST",
        COMPLAINTS,
        {
            "target_type": target_type,
            "target_id": str(target_id),
            "reason_id": reason_id,
            **extra,
        },
        key=key,
    )


async def decide(
    account: Account, case_id: str, decision: str, version: int
) -> httpx2.Response:
    return await call(
        account,
        "POST",
        f"{ADMIN}/{case_id}/decision",
        {"version": version, "decision": decision, "reason": "Checked the rules"},
    )


async def case_of(account: Account, case_id: str) -> dict[str, Any]:
    response = await account.auth.client.get(
        f"{ADMIN}/{case_id}", headers=account.headers
    )
    assert response.status_code == 200, response.text
    body: dict[str, Any] = response.json()
    return body


async def students(
    auth: Auth, places: Places, count: int, start: int = 0
) -> list[Account]:
    return [
        await new_student(auth, places, 900 + start + index) for index in range(count)
    ]


async def scalar_count(auth: Auth, model: type[Any], *where: Any) -> int:
    await auth.db.rollback()
    return int(
        await auth.db.scalar(select(func.count()).select_from(model).where(*where)) or 0
    )


async def hidden_notifications(auth: Auth) -> int:
    return await scalar_count(
        auth,
        OutboxMessage,
        OutboxMessage.topic == "notifications.send",
        OutboxMessage.payload["type"].astext == "moderation.hidden",
    )


def assert_problem(response: httpx2.Response, status: int, code: str) -> None:
    assert response.status_code == status, response.text
    assert response.headers["content-type"].startswith("application/problem+json")
    assert response.json()["code"] == code


def test_weight_formula_and_bounds_come_from_the_configuration() -> None:
    settings = Settings()
    assert reporter_weight(0, 0, 0, settings) == Decimal("1.0000")
    # The default formula is two times (a + 1) over (n + 2).
    assert reporter_weight(1, 1, 0, settings) == Decimal("1.3333")
    assert reporter_weight(1, 0, 1, settings) == Decimal("0.6667")
    assert reporter_weight(4, 4, 0, settings) == Decimal("1.6667")
    assert reporter_weight(100, 100, 0, settings) == Decimal("1.9804")
    assert reporter_weight(2, 0, 2, settings) == Decimal("0.5000")
    # Three rejected complaints in a row zero the weight.
    assert reporter_weight(3, 0, 3, settings) == Decimal("0.0000")
    assert reporter_weight(10, 7, 3, settings) == Decimal("0.0000")
    custom = settings.model_copy(
        update={
            "complaint_initial_weight": 0.5,
            "complaint_weight_scale": 10.0,
            "complaint_weight_max": 2.0,
            "complaint_false_streak": 5,
        }
    )
    assert reporter_weight(0, 0, 0, custom) == Decimal("0.5000")
    assert reporter_weight(1, 1, 0, custom) == Decimal("2.0000")
    assert reporter_weight(3, 0, 3, custom) == Decimal("2.0000")
    assert reporter_weight(5, 0, 5, custom) == Decimal("0.0000")


async def test_three_complaints_hide_until_dismissal_without_losing_state(  # noqa: PLR0913, PLR0917, PLR0915 - one flow
    owner: Account,
    borrower: Account,
    moderator: Account,
    auth: Auth,
    places: Places,
    reason: str,
) -> None:
    listing = await publish(owner, audience="community")
    pending = await reserve(borrower, listing)
    assert pending.status_code == 201, pending.text
    reporters = await students(auth, places, 3)

    first = await complain(reporters[0], "listing", listing["id"], reason)
    assert first.status_code == 201, first.text
    body = first.json()
    assert body["status"] == "open"
    assert body["reason_code"] == "spam"
    assert "weight" not in body
    second = await complain(
        reporters[1], "listing", listing["id"], reason, comment="  Resale  "
    )
    assert second.json()["comment"] == "Resale"
    assert second.json()["case_id"] == body["case_id"]
    # Two weights of 1 are below the threshold of 3.
    visible = await request(reporters[2], "GET", f"/{listing['id']}")
    assert visible.status_code == 200
    third = await complain(reporters[2], "listing", listing["id"], reason)
    assert third.status_code == 201

    row = await auth.db.get(Listing, UUID(listing["id"]), populate_existing=True)
    assert row is not None
    assert (row.status, row.held_status, row.hidden_reason) == (
        "hidden",
        "busy",
        "spam",
    )
    assert (await request(reporters[2], "GET", f"/{listing['id']}")).status_code == 404
    # The pending application is kept, not rejected.
    interaction = await auth.db.get(
        Interaction, UUID(pending.json()["id"]), populate_existing=True
    )
    assert interaction is not None
    assert interaction.status == InteractionStatus.PENDING

    hidden = await owner.auth.client.get(
        f"{API}/me/hidden-content",
        headers={**owner.headers, "Accept-Language": "en"},
    )
    assert hidden.status_code == 200
    [item] = hidden.json()["items"]
    assert item["target_id"] == listing["id"]
    assert item["source"] == "weight"
    assert item["reasons"] == [
        {"code": "spam", "name": "Reason spam", "rules_clause": "2.1"}
    ]
    assert (
        hidden.json()
        == (
            await owner.auth.client.get(
                f"{API}/me/hidden-content",
                headers={**owner.headers, "Accept-Language": "en"},
            )
        ).json()
    )
    assert (
        await borrower.auth.client.get(
            f"{API}/me/hidden-content", headers=borrower.headers
        )
    ).json()["items"] == []
    assert await hidden_notifications(auth) == 1
    [audit] = [
        record
        for record in await auth.db.scalars(select(AuditRecord))
        if record.action == "moderation.content.autohide"
    ]
    assert audit.actor_id is None
    assert audit.object_id == UUID(listing["id"])

    queue = await moderator.auth.client.get(ADMIN, headers=moderator.headers)
    [queued] = queue.json()["items"]
    assert queued["priority"] is True
    assert queued["hide_source"] == "weight"
    assert Decimal(queued["weight"]) == Decimal(3)

    case = await case_of(moderator, body["case_id"])
    assert [item["weight"] for item in case["complaints"]] == ["1.0000"] * 3
    dismissed = await decide(moderator, body["case_id"], "dismiss", case["version"])
    assert dismissed.status_code == 200, dismissed.text
    assert dismissed.json()["status"] == "dismissed"
    assert {item["status"] for item in dismissed.json()["complaints"]} == {"rejected"}

    row = await auth.db.get(Listing, UUID(listing["id"]), populate_existing=True)
    assert row is not None
    assert (row.status, row.held_status, row.hidden_reason) == ("busy", None, None)
    assert (await request(reporters[2], "GET", f"/{listing['id']}")).status_code == 200
    assert (
        await owner.auth.client.get(f"{API}/me/hidden-content", headers=owner.headers)
    ).json()["items"] == []
    standing = await auth.db.get(
        ReporterStanding, user_id(reporters[0]), populate_existing=True
    )
    assert standing is not None
    assert (standing.reviewed, standing.confirmed, standing.false_streak) == (1, 0, 1)
    again = await decide(
        moderator, body["case_id"], "uphold", dismissed.json()["version"]
    )
    assert_problem(again, 409, "complaint_case_decided")
    stale = await decide(moderator, body["case_id"], "uphold", 1)
    assert_problem(stale, 409, "complaint_case_version_conflict")
    assert stale.json()["current_version"] == dismissed.json()["version"]

    # After the decision a new complaint opens a new case with a lower weight.
    renewed = await complain(reporters[0], "listing", listing["id"], reason)
    assert renewed.status_code == 201
    assert renewed.json()["case_id"] != body["case_id"]
    new_case = await case_of(moderator, renewed.json()["case_id"])
    assert [item["weight"] for item in new_case["complaints"]] == ["0.6667"]


async def test_completed_interaction_survives_hold_and_uphold(  # noqa: PLR0913, PLR0917 - fixtures
    owner: Account,
    borrower: Account,
    moderator: Account,
    auth: Auth,
    places: Places,
    reason: str,
) -> None:
    listing, interaction = await completed(owner, borrower)
    reporters = await students(auth, places, 3, start=10)
    for reporter in reporters:
        assert (
            await complain(reporter, "listing", listing["id"], reason)
        ).status_code == 201
    row = await auth.db.get(Listing, UUID(listing["id"]), populate_existing=True)
    assert row is not None
    assert (row.status, row.held_status) == ("hidden", "completed")
    stored = await auth.db.get(
        Interaction, UUID(interaction["id"]), populate_existing=True
    )
    assert stored is not None
    assert stored.status == InteractionStatus.COMPLETED
    # The participant keeps the card of the finished interaction.
    assert (await request(borrower, "GET", f"/{listing['id']}")).status_code == 200

    case_id = (
        await moderator.auth.client.get(ADMIN, headers=moderator.headers)
    ).json()["items"][0]["id"]
    version = (await case_of(moderator, case_id))["version"]
    upheld = await decide(moderator, case_id, "uphold", version)
    assert upheld.status_code == 200
    # Upholding keeps the content hidden for the measures of #93.
    row = await auth.db.get(Listing, UUID(listing["id"]), populate_existing=True)
    assert row is not None
    assert row.status == "hidden"
    standing = await auth.db.get(
        ReporterStanding, user_id(reporters[0]), populate_existing=True
    )
    assert standing is not None
    assert (standing.reviewed, standing.confirmed, standing.false_streak) == (1, 1, 0)
    other = await publish(owner, audience="community")
    weighted = await complain(reporters[0], "listing", other["id"], reason)
    detail = await case_of(moderator, weighted.json()["case_id"])
    assert detail["complaints"][0]["weight"] == "1.3333"


async def test_headman_hides_own_area_at_once_and_elsewhere_by_weight(  # noqa: PLR0913, PLR0917 - fixtures
    owner: Account,
    staff: Account,
    moderator: Account,
    auth: Auth,
    places: Places,
    reason: str,
) -> None:
    headman = await new_student(auth, places, 950)
    await confirm_areas(headman)
    await confirm_areas(owner)
    await grant(headman, Role.HEADMAN, places)
    dormitory = await publish(owner, visibility="dormitory")
    city = await publish(owner)

    outside = await complain(headman, "listing", city["id"], reason)
    assert outside.status_code == 201
    row = await auth.db.get(Listing, UUID(city["id"]), populate_existing=True)
    assert row is not None
    assert row.status == "active"
    assert (await case_of(moderator, outside.json()["case_id"]))["priority"] is False

    inside = await complain(headman, "listing", dormitory["id"], reason)
    assert inside.status_code == 201
    row = await auth.db.get(Listing, UUID(dormitory["id"]), populate_existing=True)
    assert row is not None
    assert row.status == "hidden"
    case = await case_of(moderator, inside.json()["case_id"])
    assert (case["hide_source"], case["hidden_by_id"], case["priority"]) == (
        "headman",
        str(user_id(headman)),
        True,
    )
    [audit] = [
        record
        for record in await auth.db.scalars(select(AuditRecord))
        if record.action == "moderation.content.hide"
    ]
    assert audit.actor_id == user_id(headman)
    assert audit.own_case is True
    queue = (await moderator.auth.client.get(ADMIN, headers=moderator.headers)).json()[
        "items"
    ]
    assert [item["id"] for item in queue] == [case["id"], outside.json()["case_id"]]
    # The older headman case has priority, but an automatically hidden case leads.
    for index in range(951, 953):
        reporter = await new_student(auth, places, index)
        filed = await complain(reporter, "listing", city["id"], reason)
        assert filed.status_code == 201, filed.text

    first = await moderator.auth.client.get(
        f"{ADMIN}?size=1", headers=moderator.headers
    )
    assert first.status_code == 200, first.text
    first_page = first.json()
    assert first_page["items"][0]["id"] == outside.json()["case_id"]
    assert first_page["items"][0]["auto_hidden_at"] is not None
    second = await moderator.auth.client.get(
        ADMIN,
        params={"size": 1, "cursor": first_page["next_page"]},
        headers=moderator.headers,
    )
    assert second.status_code == 200, second.text
    assert second.json()["items"][0]["id"] == case["id"]

    # A staff member cannot read the student-only dormitory listing at all.
    refused = await complain(staff, "listing", dormitory["id"], reason)
    assert_problem(refused, 404, "not_found")


async def test_repeat_policy_and_parallel_complaints_count_once(
    owner: Account, moderator: Account, auth: Auth, places: Places, reason: str
) -> None:
    listing = await publish(owner, audience="community")
    [single] = await students(auth, places, 1, start=20)
    responses = await asyncio.gather(
        *(complain(single, "listing", listing["id"], reason) for _ in range(4))
    )
    assert sorted(response.status_code for response in responses) == [
        200,
        200,
        200,
        201,
    ]
    assert len({response.json()["id"] for response in responses}) == 1
    repeat = await complain(single, "profile", user_id(owner), reason)
    assert repeat.status_code == 201
    again = await complain(single, "profile", user_id(owner), reason)
    assert again.status_code == 200
    assert again.json()["id"] == repeat.json()["id"]

    others = await students(auth, places, 4, start=30)
    results = await asyncio.gather(
        *(complain(other, "listing", listing["id"], reason) for other in others)
    )
    assert [response.status_code for response in results] == [201] * 4
    case = await case_of(moderator, responses[0].json()["case_id"])
    assert len(case["complaints"]) == 5
    assert Decimal(case["weight"]) == Decimal(5)
    assert await hidden_notifications(auth) == 1
    assert (
        await scalar_count(
            auth, AuditRecord, AuditRecord.action == "moderation.content.autohide"
        )
        == 1
    )
    assert (
        await scalar_count(
            auth,
            ComplaintCase,
            ComplaintCase.target_id == UUID(listing["id"]),
        )
        == 1
    )


async def test_rate_limit_counts_filed_complaints_per_window(
    owner: Account, auth: Auth, places: Places, reason: str
) -> None:
    configure(auth, complaint_limit=2)
    [reporter] = await students(auth, places, 1, start=40)
    now = clock.now()
    with time_machine.travel(now, tick=False):
        listings = [await publish(owner, audience="community") for _ in range(3)]
        for listing in listings[:2]:
            assert (
                await complain(reporter, "listing", listing["id"], reason)
            ).status_code == 201
        # A repeat returns the first complaint and does not use the quota.
        assert (
            await complain(reporter, "listing", listings[0]["id"], reason)
        ).status_code == 200
        limited = await complain(reporter, "listing", listings[2]["id"], reason)
        assert_problem(limited, 429, "complaint_rate_limited")
        assert int(limited.headers["Retry-After"]) == 86400
    with time_machine.travel(now + timedelta(days=1, seconds=1), tick=False):
        assert (
            await complain(reporter, "listing", listings[2]["id"], reason)
        ).status_code == 201


async def test_threshold_and_weights_are_configurable(
    owner: Account, moderator: Account, auth: Auth, places: Places, reason: str
) -> None:
    configure(auth, complaint_hide_threshold=1.0)
    [reporter] = await students(auth, places, 1, start=50)
    listing = await publish(owner, audience="community")
    filed = await complain(reporter, "listing", listing["id"], reason)
    assert filed.status_code == 201
    row = await auth.db.get(Listing, UUID(listing["id"]), populate_existing=True)
    assert row is not None
    assert row.status == "hidden"

    # Three dismissed complaints in a row zero the complainant's weight.
    configure(auth, complaint_hide_threshold=3.0)
    case_id = filed.json()["case_id"]
    version = (await case_of(moderator, case_id))["version"]
    assert (await decide(moderator, case_id, "dismiss", version)).status_code == 200
    for index in range(2):
        target = await new_student(auth, places, 960 + index)
        filed = await complain(reporter, "profile", user_id(target), reason)
        case_id = filed.json()["case_id"]
        version = (await case_of(moderator, case_id))["version"]
        assert (await decide(moderator, case_id, "dismiss", version)).status_code == 200
    zero = await complain(reporter, "profile", user_id(owner), reason)
    detail = await case_of(moderator, zero.json()["case_id"])
    assert detail["complaints"][0]["weight"] == "0.0000"


async def test_access_reasons_and_validation(
    owner: Account,
    borrower: Account,
    staff: Account,
    auth: Auth,
    reason: str,
) -> None:
    listing = await publish(owner)
    inactive = await add_reason(auth, "inactive", active=False)
    assert_problem(
        await complain(owner, "listing", listing["id"], reason),
        422,
        "complaint_own_content",
    )
    assert_problem(
        await complain(borrower, "listing", listing["id"], inactive),
        422,
        "complaint_reason_invalid",
    )
    assert_problem(
        await complain(borrower, "listing", listing["id"], str(uuid4())),
        422,
        "complaint_reason_invalid",
    )
    assert_problem(
        await complain(borrower, "listing", uuid4(), reason), 404, "not_found"
    )
    assert_problem(
        await complain(borrower, "profile", uuid4(), reason), 404, "not_found"
    )
    assert_problem(
        await complain(borrower, "review", uuid4(), reason), 404, "not_found"
    )
    assert_problem(
        await complain(borrower, "message", uuid4(), reason), 404, "not_found"
    )
    # A student-only listing is not readable by an employee.
    assert_problem(
        await complain(staff, "listing", listing["id"], reason), 404, "not_found"
    )
    assert_problem(
        await complain(
            borrower,
            "listing",
            listing["id"],
            reason,
            message_ids=[str(uuid4())],
        ),
        422,
        "complaint_messages_invalid",
    )
    assert_problem(
        await complain(borrower, "listing", listing["id"], reason, comment="x" * 1001),
        422,
        "complaint_comment_invalid",
    )
    invalid = await complain(borrower, "group", listing["id"], reason)
    assert_problem(invalid, 422, "validation_failed")
    assert await scalar_count(auth, Complaint) == 0

    # The complainant reads their own complaints only.
    filed = await complain(borrower, "listing", listing["id"], reason)
    own = await borrower.auth.client.get(
        f"{COMPLAINTS}/{filed.json()['id']}", headers=borrower.headers
    )
    assert own.json() == filed.json()
    foreign = await owner.auth.client.get(
        f"{COMPLAINTS}/{filed.json()['id']}", headers=owner.headers
    )
    assert_problem(foreign, 404, "not_found")
    mine = await borrower.auth.client.get(COMPLAINTS, headers=borrower.headers)
    assert [item["id"] for item in mine.json()["items"]] == [filed.json()["id"]]
    assert (await owner.auth.client.get(COMPLAINTS, headers=owner.headers)).json()[
        "items"
    ] == []


async def test_idempotency_key_replays_and_rejects_another_body(
    owner: Account, borrower: Account, auth: Auth, reason: str
) -> None:
    listing = await publish(owner, audience="community")
    key = str(uuid4())
    first = await complain(borrower, "listing", listing["id"], reason, key=key)
    assert first.status_code == 201
    replay = await complain(borrower, "listing", listing["id"], reason, key=key)
    assert replay.status_code == 201
    assert replay.json() == first.json()
    other = await complain(borrower, "profile", user_id(owner), reason, key=key)
    assert_problem(other, 422, "idempotency_key_reused")
    assert await scalar_count(auth, Complaint) == 1


async def test_review_complaints_hide_and_restore_the_review(  # noqa: PLR0913, PLR0917 - fixtures
    owner: Account,
    borrower: Account,
    moderator: Account,
    auth: Auth,
    places: Places,
    reason: str,
) -> None:
    listing, interaction = await completed(owner, borrower)
    assert (await review(owner, listing, interaction, 1, text="Bad")).status_code == 201
    assert (await review(borrower, listing, interaction, 5)).status_code == 201
    review_id = (await state(borrower, listing, interaction)).json()["theirs"]["id"]
    reporters = await students(auth, places, 3, start=60)
    for reporter in reporters:
        assert (
            await complain(reporter, "review", review_id, reason)
        ).status_code == 201
    stored = await auth.db.get(Review, UUID(review_id), populate_existing=True)
    assert stored is not None
    assert stored.hidden_at is not None
    assert stored.hidden_by_id is None
    assert (stored.rating, stored.text) == (1, "Bad")
    # A hidden review is no longer readable, so it cannot be reported.
    late = await new_student(auth, places, 970)
    assert_problem(await complain(late, "review", review_id, reason), 404, "not_found")

    case_id = (
        await moderator.auth.client.get(
            ADMIN, params={"target_type": "review"}, headers=moderator.headers
        )
    ).json()["items"][0]["id"]
    version = (await case_of(moderator, case_id))["version"]
    assert (await decide(moderator, case_id, "dismiss", version)).status_code == 200
    stored = await auth.db.get(Review, UUID(review_id), populate_existing=True)
    assert stored is not None
    assert stored.hidden_at is None
    restored = await hidden_notifications(auth)
    assert restored == 2  # hidden, then restored


async def test_message_complaint_keeps_an_immutable_snapshot(  # noqa: PLR0913, PLR0917 - fixtures
    owner: Account,
    borrower: Account,
    staff: Account,
    moderator: Account,
    auth: Auth,
    reason: str,
) -> None:
    chat = await create_chat(borrower, owner)
    assert chat.status_code == 201, chat.text
    chat_id = chat.json()["id"]
    insult = await send_message(owner, chat_id, "the original insult")
    context = await send_message(borrower, chat_id, "please stop")
    insult_id = insult.json()["id"]
    other_chat = (await create_chat(borrower, staff)).json()["id"]
    foreign = await send_message(staff, other_chat, "another chat")

    outsider = await complain(staff, "message", insult_id, reason)
    assert_problem(outsider, 404, "chat_not_found")
    mixed = await complain(
        borrower,
        "message",
        insult_id,
        reason,
        message_ids=[foreign.json()["id"]],
    )
    assert_problem(mixed, 422, "complaint_messages_invalid")
    assert_problem(
        await complain(owner, "message", insult_id, reason),
        422,
        "complaint_own_content",
    )
    filed = await complain(
        borrower,
        "message",
        insult_id,
        reason,
        message_ids=[context.json()["id"], insult_id],
    )
    assert filed.status_code == 201, filed.text
    assert filed.json()["message_ids"] == [insult_id, context.json()["id"]]
    assert (
        await edit(owner, chat_id, UUID(insult_id), "edited later")
    ).status_code == 200

    await auth.db.rollback()
    snapshots = {
        str(row.message_id): row.text
        for row in await auth.db.scalars(
            select(ChatMessageSnapshot).where(
                ChatMessageSnapshot.complaint_id == UUID(filed.json()["id"])
            )
        )
    }
    assert snapshots == {
        insult_id: "the original insult",
        context.json()["id"]: "please stop",
    }
    # Messages are not hidden; the moderator API exposes ids, not texts.
    case = await case_of(moderator, filed.json()["case_id"])
    assert case["hidden_at"] is None
    assert "text" not in case["complaints"][0]
    await auth.db.rollback()
    [access] = await auth.db.scalars(
        select(AuditRecord).where(
            AuditRecord.action == "moderation.complaint_case.read"
        )
    )
    assert access.object_id == UUID(case["id"])
    assert access.actor_id == user_id(moderator)
    assert set(access.participant_ids) == {user_id(owner), user_id(borrower)}


async def test_decision_is_limited_to_moderators_and_administrators(  # noqa: PLR0913, PLR0917 - roles
    owner: Account,
    borrower: Account,
    staff: Account,
    moderator: Account,
    administrator: Account,
    auth: Auth,
    places: Places,
    reason: str,
) -> None:
    first = await complain(borrower, "profile", user_id(owner), reason)
    second = await complain(borrower, "profile", user_id(staff), reason)
    case_id = first.json()["case_id"]
    headman = await new_student(auth, places, 980)
    await grant(headman, Role.HEADMAN, places)
    for account in (borrower, owner, staff, headman):
        refused = await decide(account, case_id, "uphold", 1)
        assert_problem(refused, 403, "forbidden")
        listed = await account.auth.client.get(ADMIN, headers=account.headers)
        assert_problem(listed, 403, "forbidden")
    version = (await case_of(moderator, case_id))["version"]
    assert (await decide(moderator, case_id, "uphold", version)).status_code == 200
    other = second.json()["case_id"]
    version = (await case_of(administrator, other))["version"]
    decided = await decide(administrator, other, "dismiss", version)
    assert decided.status_code == 200
    [audit] = [
        record
        for record in await auth.db.scalars(select(AuditRecord))
        if record.action == "moderation.complaint.decide"
        and record.object_id == UUID(other)
    ]
    assert audit.actor_id == user_id(administrator)
    assert audit.own_case is False
    assert set(audit.participant_ids) == {user_id(staff), user_id(borrower)}
    invalid = await call(
        moderator,
        "POST",
        f"{ADMIN}/{case_id}/decision",
        {"version": 1, "decision": "uphold", "reason": " "},
    )
    assert_problem(invalid, 422, "complaint_decision_reason_invalid")


async def test_every_account_type_may_complain(
    owner: Account, auth: Auth, places: Places, reason: str
) -> None:
    employee = Account(auth, await auth.login(email="employee@staff.example"))
    assert (await employee.put(moscow_profile(places, course=None))).status_code == 200
    listing = await publish(owner, audience="community")
    filed = await complain(employee, "listing", listing["id"], reason)
    assert filed.status_code == 201, filed.text
