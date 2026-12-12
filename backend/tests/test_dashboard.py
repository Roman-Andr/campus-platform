"""Known-answer dashboard queries and filtering on PostgreSQL."""

import asyncio
import csv
from codecs import BOM_UTF8
from datetime import UTC, datetime, timedelta
from io import StringIO
from typing import Any
from unittest.mock import AsyncMock
from uuid import UUID, uuid4

import pytest
import time_machine
from sqlalchemy import func, select

from campus.core.audit import AuditRecord, record_action
from campus.modules.administration import dashboard
from campus.modules.administration.dashboard_csv import csv_cell
from campus.modules.ai.conversations import get_conversation
from campus.modules.ai.models import AssistantAction, AssistantTurn, DailyUsage
from campus.modules.ai.policy import effective_policy, policy_row
from campus.modules.ai.usage import reserve, settle
from campus.modules.identity import SignInActivity, User
from campus.modules.listings import (
    Category,
    Interaction,
    Listing,
    ListingEvent,
    Meeting,
)
from campus.modules.moderation import Appeal, ComplaintCase, Dispute
from tests.test_audit import Staff, staff
from tests.test_identity import Auth, refresh
from tests.test_profile import Places, auth, places

__all__ = ["auth", "places", "staff"]

URL = "/api/v1/admin/dashboard"
EXPORT = f"{URL}/export"
EXPORT_ACTION = "dashboard.report.export"
FIRST = "2026-09-01"
SECOND = "2026-09-02"
PERM_MIDNIGHT = datetime(2026, 8, 31, 19, tzinfo=UTC)
MOSCOW_MIDNIGHT = PERM_MIDNIGHT + timedelta(hours=2)
END = PERM_MIDNIGHT + timedelta(days=2)
RANGE = {"start": FIRST, "end": SECOND}
CATEGORY_RU = 'Категория, "цитата"\nлиния'


@pytest.mark.parametrize(
    ("role", "status"),
    [
        ("admin", 200),
        ("moderator", 403),
        ("headman", 403),
        ("student", 403),
        ("alumni", 403),
        ("employee", 403),
        ("anonymous", 401),
    ],
)
async def test_export_role_matrix(staff: Staff, role: str, status: int) -> None:
    account = staff.accounts.get(role)
    response = await staff.auth.client.get(
        f"{EXPORT}/activity", headers=account.headers if account else None, params=RANGE
    )
    assert response.status_code == status, response.text
    audit_count = await staff.auth.db.scalar(
        select(func.count())
        .select_from(AuditRecord)
        .where(AuditRecord.action == EXPORT_ACTION)
    )
    if status == 200:
        assert response.headers["content-type"] == "text/csv; charset=utf-8"
        assert audit_count == 1
    else:
        assert response.headers["content-type"] == "application/problem+json"
        assert response.json()["code"] == (
            "unauthorized" if status == 401 else "forbidden"
        )
        assert audit_count == 0


async def test_csv_query_does_not_load_unrelated_statistics(
    staff: Staff, monkeypatch: pytest.MonkeyPatch
) -> None:
    unrelated = AsyncMock(side_effect=AssertionError("Unrequested dashboard section"))
    for section in (
        "activity",
        "listing_statistics",
        "trust_statistics",
        "ai_statistics",
    ):
        monkeypatch.setattr(dashboard, section, unrelated)

    response = await staff.auth.client.get(
        f"{EXPORT}/moderation-summary",
        headers={**staff.admin.headers, "Accept-Language": "en"},
        params=RANGE,
    )

    assert response.status_code == 200, response.text
    assert response.content.startswith(BOM_UTF8)
    unrelated.assert_not_awaited()


@pytest.mark.parametrize("prefix", ["=", "+", "-", "@", "\t", "\r", "\n", "  ="])
def test_csv_formula_prefixes(prefix: str) -> None:
    value = prefix + "Label"
    assert csv_cell(value) == "'" + value


async def test_default_bounds_and_problems(staff: Staff, places: Places) -> None:
    staff.auth.app.state.settings = staff.auth.settings.model_copy(
        update={"dashboard_max_days": 3}
    )
    client = staff.auth.client
    headers = staff.admin.headers
    async with staff.auth.peer("127.1.1.9") as peer:
        response = await peer.get(URL, headers=headers)
    assert response.status_code == 200, response.text
    data = response.json()
    assert data["max_days"] == 3
    assert len(data["activity"]) == 3
    assert data["activity"][-1]["dau"] == len(staff.accounts)
    assert data["end"] == data["today"]

    for params, code in [
        ({"start": SECOND, "end": FIRST}, "dashboard_period_invalid"),
        ({"start": FIRST, "end": "2026-09-04"}, "dashboard_period_invalid"),
        ({"end": "9999-12-31"}, "dashboard_period_invalid"),
        ({"faculty_id": str(uuid4())}, "dashboard_area_invalid"),
        (
            {
                "faculty_id": str(places.perm_faculty),
                "dormitory_id": str(places.perm_dormitory),
            },
            "dashboard_area_invalid",
        ),
    ]:
        for path in (URL, f"{EXPORT}/activity"):
            response = await client.get(path, headers=headers, params=params)
            assert response.status_code == 422
            assert response.headers["content-type"] == "application/problem+json"
            assert response.json()["code"] == code

    response = await client.get(f"{EXPORT}/unknown", headers=headers, params=RANGE)
    assert response.status_code == 422
    assert response.headers["content-type"] == "application/problem+json"


async def test_refresh_records_activity_while_account_is_locked(auth: Auth) -> None:
    tokens = await auth.login()
    user_id = UUID(tokens["user"]["id"])
    # A concurrent sign-in can already hold this lock while it is waiting
    # to revoke the session that the refresh is rotating.
    await auth.db.scalar(select(User.id).where(User.id == user_id).with_for_update())
    try:
        async with asyncio.timeout(5):
            response = await refresh(auth, tokens["refresh_token"])
        assert response.status_code == 200, response.text
    finally:
        await auth.db.rollback()

    count = await auth.db.scalar(
        select(func.count())
        .select_from(SignInActivity)
        .where(SignInActivity.user_id == user_id)
    )
    assert count == 2


async def add_activity(staff: Staff, places: Places) -> None:
    db = staff.auth.db
    for index, hours in enumerate((0, -24, -192, -720, 48, -1)):
        at = PERM_MIDNIGHT + timedelta(hours=hours)
        local = index < 5
        user = User(
            email=f"dash-{index}@university.example",
            first_name="Test",
            last_name="User",
            account_type="student",
            created_at=at,
            city_id=places.perm if local else places.moscow,
            dormitory_id=places.perm_dormitory if local else places.dubki,
            faculty_id=places.perm_faculty if local else places.economics,
        )
        db.add(user)
        await db.flush()
        db.add(SignInActivity(user_id=user.id, occurred_at=at))
        if index == 0:
            # A login and refresh on the same day count once. The next day's
            # refresh counts even though the session was created yesterday.
            for offset in (1, 24):
                db.add(
                    SignInActivity(
                        user_id=user.id, occurred_at=at + timedelta(hours=offset)
                    )
                )


async def add_listings(staff: Staff, places: Places) -> Listing:
    db = staff.auth.db
    category = Category(code="dashboard-test", name_ru=CATEGORY_RU, name_en="Test")
    db.add(category)
    await db.flush()
    listings = []
    for kind, local in [("help", True), ("exchange", True), ("skill", False)]:
        listing = Listing(
            author_id=staff.id("student"),
            title=kind,
            description="Dashboard fixture",
            kind=kind,
            visibility="dormitory",
            city_id=places.perm if local else places.moscow,
            dormitory_id=places.perm_dormitory if local else places.dubki,
            category_id=category.id,
        )
        db.add(listing)
        await db.flush()
        listings.append(listing)
        at = END if kind == "exchange" else PERM_MIDNIGHT
        db.add(
            ListingEvent(
                listing_id=listing.id,
                action="published",
                status="active",
                version=1,
                created_at=at,
            )
        )
    listing = listings[0]
    for index, method in enumerate(("qr", "qr", "no_meeting", "moderator")):
        day = PERM_MIDNIGHT if index < 3 else PERM_MIDNIGHT + timedelta(days=1)
        interaction = Interaction(
            listing_id=listing.id,
            participant_id=staff.id("headman"),
            status="completed",
            completion_method=method,
            completed_at=day,
            completion_weight=1.0,
        )
        db.add(interaction)
        await db.flush()
        if method == "moderator":
            db.add(
                Meeting(
                    interaction_id=interaction.id,
                    scheduled_at=day,
                    scheduled_by_id=staff.id("student"),
                    location="Campus",
                )
            )
        db.add(
            ListingEvent(
                listing_id=listing.id,
                interaction_id=interaction.id,
                action="completed",
                previous_status="accepted",
                status="completed",
                created_at=day,
                version=index + 2,
                offline_qr=index == 1,
            )
        )

    for index, (previous, status, late) in enumerate(
        [
            ("accepted", "no_show", False),
            ("no_show", "no_show", False),
            ("accepted", "cancelled", True),
            ("accepted", "cancelled", False),
            ("pending", "cancelled", False),
        ],
        start=6,
    ):
        interaction = Interaction(
            listing_id=listing.id, participant_id=staff.id("headman"), status=status
        )
        db.add(interaction)
        await db.flush()
        db.add(
            ListingEvent(
                listing_id=listing.id,
                interaction_id=interaction.id,
                action=status,
                previous_status=previous,
                status=status,
                version=index,
                created_at=PERM_MIDNIGHT + timedelta(hours=1),
                details={"late": late},
            )
        )
    return listing


async def add_reviews(staff: Staff, listing: Listing) -> None:
    db = staff.auth.db
    reviewed = MOSCOW_MIDNIGHT + timedelta(hours=2)
    admin_id = staff.id("admin")
    user_id = staff.id("student")
    for hours in (4, 20):
        db.add(
            ComplaintCase(
                target_type="listing",
                target_id=listing.id,
                author_id=user_id,
                status="dismissed",
                opened_at=reviewed - timedelta(hours=hours),
                decided_at=reviewed,
                decided_by_id=admin_id,
                decision_reason="Reviewed",
            )
        )
    db.add(
        ComplaintCase(
            target_type="listing",
            target_id=listing.id,
            author_id=user_id,
            status="open",
            opened_at=reviewed - timedelta(days=4),
            auto_hidden_at=reviewed - timedelta(days=3),
        )
    )
    db.add(
        Dispute(
            listing_id=listing.id,
            kind="no_show",
            status="resolved",
            action="keep",
            resolution="Reviewed",
            resolved_by_id=admin_id,
            resolved_at=reviewed,
            opened_at=reviewed - timedelta(hours=25),
            event_at=reviewed - timedelta(days=2),
        )
    )
    decision = await record_action(
        db,
        actor_id=admin_id,
        action="moderation.dispute.resolve",
        object_type="dispute",
        participant_ids=[admin_id, user_id],
    )
    # The journal is append-only. Use the test clock for the historical entry.
    assert decision.own_case
    with time_machine.travel(reviewed, tick=False):
        await record_action(
            db,
            actor_id=admin_id,
            action="moderation.complaint.decide",
            object_type="complaint_case",
            participant_ids=[admin_id],
        )
        await record_action(
            db,
            actor_id=admin_id,
            action="moderation.conversation.view",
            object_type="complaint_case",
            participant_ids=[admin_id],
        )
    db.add(
        Appeal(
            decision_id=decision.id,
            target="dispute_resolution",
            appellant_id=user_id,
            created_at=reviewed - timedelta(hours=5),
            reason="Appeal",
            outcome="dismissed",
            reviewer_id=staff.id("moderator"),
            decided_at=reviewed + timedelta(days=1),
            decision_reason="Reviewed",
        )
    )


async def add_ai_usage(staff: Staff) -> None:
    db = staff.auth.db
    settings = staff.auth.settings
    user_id = staff.id("student")
    policy = effective_policy(await policy_row(db), settings)
    with time_machine.travel(MOSCOW_MIDNIGHT, tick=False):
        for embedding, split in ((False, (200, 80)), (True, (100, 0))):
            charge = await reserve(
                db, user_id, settings, policy, 300, embedding=embedding
            )
            await settle(db, settings, charge, sum(split), split)
        refunded = await reserve(db, user_id, settings, policy, 300, embedding=False)
        await settle(db, settings, refunded, None)
    with time_machine.travel(MOSCOW_MIDNIGHT + timedelta(days=1), tick=False):
        unknown = await reserve(db, user_id, settings, policy, 300, embedding=False)
        await settle(db, settings, unknown, 400)
    quota = (
        await db.execute(
            select(func.sum(DailyUsage.requests), func.sum(DailyUsage.tokens))
        )
    ).one()
    assert tuple(quota) == (3, 780)

    conversation = await get_conversation(db, user_id, None)
    turn = AssistantTurn(
        user_id=user_id,
        conversation_id=conversation.id,
        prompt="A prompt",
        created_at=MOSCOW_MIDNIGHT,
    )
    db.add(turn)
    await db.flush()
    for state in ("proposed", "confirmed", "executed", "failed", "rejected", "expired"):
        db.add(
            AssistantAction(
                turn_id=turn.id,
                operation="operation",
                parameters={},
                target_id=uuid4(),
                target_label="Target",
                state=state,
                created_at=MOSCOW_MIDNIGHT,
                expires_at=MOSCOW_MIDNIGHT + timedelta(hours=1),
            )
        )


async def test_dashboard_aggregates_by_campus_day(staff: Staff, places: Places) -> None:
    staff.auth.app.state.settings = staff.auth.settings.model_copy(
        update={
            "complaint_target_time": timedelta(hours=10),
            "dashboard_ai_chat_input_usd_per_million": 5,
            "dashboard_ai_chat_output_usd_per_million": 10,
            "dashboard_ai_embedding_usd_per_million": 2,
        }
    )

    await add_activity(staff, places)
    listing = await add_listings(staff, places)
    await add_reviews(staff, listing)
    await add_ai_usage(staff)
    await staff.auth.db.commit()
    filters = {**RANGE, "dormitory_id": str(places.perm_dormitory)}
    response = await staff.auth.client.get(
        URL, headers=staff.admin.headers, params=filters
    )
    assert response.status_code == 200, response.text
    data = response.json()
    assert data["area_timezone"] == "Asia/Yekaterinburg"
    assert data["university_timezone"] == "Europe/Moscow"
    assert data["activity"] == [
        {"day": FIRST, "dau": 1, "wau": 2, "mau": 3, "registrations": 1},
        {"day": SECOND, "dau": 1, "wau": 2, "mau": 3, "registrations": 0},
    ]
    assert data["scenarios"] == [
        {"day": FIRST, "kind": "help", "published": 1, "completed": 3},
        {"day": SECOND, "kind": "help", "published": 0, "completed": 1},
    ]
    assert [(row["name_en"], row["published"]) for row in data["categories"]] == [
        ("Test", 1)
    ]
    assert data["trust"] == [
        {
            "day": FIRST,
            "completed_with_meeting": 2,
            "qr": 2,
            "offline_qr": 1,
            "no_shows": 1,
            "cancelled_after_acceptance": 2,
            "late_cancellations": 1,
            "own_case_decisions": 1,
            "qr_share": 1.0,
        },
        {
            "day": SECOND,
            "completed_with_meeting": 1,
            "qr": 0,
            "offline_qr": 0,
            "no_shows": 0,
            "cancelled_after_acceptance": 0,
            "late_cancellations": 0,
            "own_case_decisions": 0,
            "qr_share": 0.0,
        },
    ]
    reviews = {row["kind"]: row for row in data["reviews"]}
    assert reviews["complaint"] == {
        "kind": "complaint",
        "target_hours": 10.0,
        "resolved": 2,
        "median_hours": 12.0,
        "p90_hours": pytest.approx(18.4),
        "resolved_late": 1,
        "open_overdue": 0,
    }
    assert reviews["auto_hidden"]["target_hours"] == 24.0
    assert reviews["auto_hidden"]["open_overdue"] == 1
    assert reviews["dispute"]["target_hours"] == 24.0
    assert reviews["dispute"]["resolved_late"] == 1
    assert reviews["appeal"]["target_hours"] == 72.0
    assert reviews["appeal"]["median_hours"] == 29.0
    assert [(r["day"], r["kind"], r["resolved"]) for r in data["review_days"]] == [
        (SECOND, "appeal", 1),
        (FIRST, "complaint", 2),
        (FIRST, "dispute", 1),
    ]
    first, second = data["ai"]
    assert first == {
        "day": FIRST,
        "requests": 2,
        "input_tokens": 300,
        "output_tokens": 80,
        "unallocated_tokens": 0,
        "estimated_cost_usd": pytest.approx(0.002),
        "proposed": 6,
        "confirmed": 3,
        "rejected": 1,
        "expired": 1,
        "confirmed_share": 0.5,
        "rejected_share": pytest.approx(1 / 6),
        "expired_share": pytest.approx(1 / 6),
    }
    assert second["requests"] == 1
    assert second["unallocated_tokens"] == 400
    assert second["estimated_cost_usd"] is None

    faculty = await staff.auth.client.get(
        URL,
        headers=staff.admin.headers,
        params={**RANGE, "faculty_id": str(places.perm_faculty)},
    )
    assert faculty.status_code == 200, faculty.text
    assert faculty.json()["activity"] == data["activity"]
    assert faculty.json()["scenarios"] == []
    assert faculty.json()["reviews"] == data["reviews"]
    assert faculty.json()["ai"] == data["ai"]

    await assert_csv_reports(staff, filters, data)


async def assert_csv_reports(
    staff: Staff, filters: dict[str, str], data: dict[str, Any]
) -> None:
    headers = {**staff.admin.headers, "Accept-Language": "en"}
    # Each ordered field list is the CSV contract for that dashboard table.
    for report, table, fields in [
        ("activity", "activity", "day dau wau mau registrations"),
        ("scenarios", "scenarios", "day kind published completed"),
        ("categories", "categories", "name_en published"),
        (
            "trust",
            "trust",
            "day completed_with_meeting qr offline_qr no_shows "
            "cancelled_after_acceptance late_cancellations own_case_decisions qr_share",
        ),
        (
            "moderation-daily",
            "review_days",
            "day kind resolved median_hours p90_hours resolved_late",
        ),
        (
            "moderation-summary",
            "reviews",
            "kind target_hours resolved median_hours p90_hours resolved_late "
            "open_overdue",
        ),
        (
            "ai",
            "ai",
            "day requests input_tokens output_tokens unallocated_tokens "
            "estimated_cost_usd proposed confirmed rejected expired "
            "confirmed_share rejected_share expired_share",
        ),
    ]:
        response = await staff.auth.client.get(
            f"{EXPORT}/{report}", headers=headers, params=filters
        )
        assert response.status_code == 200, response.text
        assert response.headers["content-disposition"] == (
            f'attachment; filename="campus-{report}-{FIRST}-{SECOND}.csv"'
        )
        assert response.headers["content-language"] == "en"
        assert response.headers["cache-control"] == "private, no-store"
        assert response.content.startswith(BOM_UTF8)
        content = response.content.decode("utf-8-sig")
        headings, *rows = csv.reader(StringIO(content, newline=""))
        if report == "activity":
            assert headings == ["Date", "DAU", "WAU", "MAU", "New registrations"]
        assert len(headings) == len(fields.split())
        assert rows == [
            ["" if row[field] is None else str(row[field]) for field in fields.split()]
            for row in data[table]
        ]

    localized = await staff.auth.client.get(
        f"{EXPORT}/categories",
        headers={**headers, "Accept-Language": "ru-RU"},
        params=filters,
    )
    assert localized.status_code == 200, localized.text
    assert localized.headers["content-language"] == "ru"
    assert localized.content.decode("utf-8-sig") == (
        'Категория,Опубликовано\r\n"Категория, ""цитата""\nлиния",1\r\n'
    )
    audit = await staff.auth.client.get(
        "/api/v1/admin/audit", headers=headers, params={"action": EXPORT_ACTION}
    )
    assert audit.status_code == 200, audit.text
    records = audit.json()["items"]
    assert len(records) == 8
    for record in records:
        assert record["actor_id"] == str(staff.id("admin"))
        assert record["object_type"] == "dashboard_report"
        assert record["details"] == {
            "report": record["details"]["report"],
            **filters,
            "faculty_id": None,
        }
    assert sorted(record["details"]["report"] for record in records) == [
        "activity",
        "ai",
        "categories",
        "categories",
        "moderation-daily",
        "moderation-summary",
        "scenarios",
        "trust",
    ]
