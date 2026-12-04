"""Badge rules, privacy and delivery on migrated PostgreSQL."""

import asyncio
from datetime import timedelta
from uuid import UUID

import pytest
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncEngine

from campus.core import clock
from campus.core.anonymization import AccountAnonymized, dispatch_account_anonymized
from campus.core.data_export import build_archive
from campus.core.db import create_session_factory
from campus.core.jobs import JobInfo
from campus.modules.identity import User
from campus.modules.identity.models import Block
from campus.modules.listings import CompletionMethod, Interaction, Listing
from campus.modules.listings.models import LostAndFound, Skill
from campus.modules.notifications import Notification, NotificationSettings
from campus.modules.reputation import AttendanceRecord, NoShowMark, NoShowStatus
from campus.modules.reputation.badges import (
    BADGE_AWARDED,
    BADGE_CHECK_TOPIC,
    award_badges,
    backfill_badges,
    badge_counts,
    check_delivered_badges,
    export_badges,
)
from tests.test_listings import auth, borrower, owner, places, staff
from tests.test_profile import Account, Places
from tests.test_public_profile import user_id, view
from tests.test_reviews import completed, new_student, run_outbox

__all__ = ["auth", "borrower", "owner", "places", "staff"]


async def activity(  # noqa: PLR0913 - scenario inputs
    owner: Account,
    borrower: Account,
    places: Places,
    kind: str,
    *,
    status: str = "completed",
    method: CompletionMethod = CompletionMethod.QR,
    direction: str = "teach",
    future: bool = False,
) -> tuple[Listing, Interaction]:
    now = clock.now()
    fields = {}
    if kind in {"event", "ride"}:
        outcome = now + timedelta(hours=2) if future else now - timedelta(days=2)
        fields = {
            "event_starts_at": outcome - timedelta(hours=1),
            "event_ends_at": outcome,
            "event_location": "Campus",
            "event_capacity": 8,
            "event_attendance_mode": "self",
        }
    if kind == "purchase":
        fields = {
            "purchase_stage": "fixed",
            "purchase_unit_price": 10,
            "purchase_min_units": 1,
            "purchase_max_units": 8,
            "purchase_fixed_units": 2,
            "purchase_collection_deadline": now - timedelta(days=1),
        }
    listing = Listing(
        kind=kind,
        author_id=user_id(owner),
        title="Badge activity",
        description="Badge test fixture",
        city_id=places.moscow,
        visibility="university",
        status="active",
        **fields,
    )
    db = owner.auth.db
    db.add(listing)
    await db.flush()
    if kind == "skill":
        db.add(Skill(listing_id=listing.id, direction=direction))
    if kind == "lost_and_found":
        db.add(
            LostAndFound(
                listing_id=listing.id,
                direction=direction,
                category="item",
                occurred_on=now.date(),
            )
        )
    interaction = Interaction(
        listing_id=listing.id,
        participant_id=user_id(borrower),
        status=status,
        slot=None,
        completion_method=method if status == "completed" else None,
        completed_at=now if status == "completed" else None,
        completion_weight=1.0 if status == "completed" else None,
    )
    db.add(interaction)
    await db.flush()
    return listing, interaction


def mark(listing: Listing, interaction: Interaction) -> AttendanceRecord:
    return AttendanceRecord(
        listing_id=listing.id,
        interaction_id=interaction.id,
        participant_id=interaction.participant_id,
        marked_by_id=interaction.participant_id,
        marked_at=clock.now(),
        method="self",
    )


@pytest.mark.parametrize(
    ("code", "kind", "direction", "author_earns", "target"),
    [
        ("first_step", "giveaway", "teach", True, 1),
        ("generous_hand", "giveaway", "teach", True, 5),
        ("mentor", "skill", "learn", False, 10),
        ("lifelong_student", "skill", "teach", False, 5),
        ("helping_hand", "help", "teach", False, 10),
        ("group_buyer", "purchase", "teach", True, 3),
        ("good_find", "lost_and_found", "lost", False, 1),
        ("reliable", "giveaway", "teach", True, 20),
    ],
)
async def test_direct_award_threshold(  # noqa: PLR0913, PLR0917 - parameterized scenario
    owner: Account,
    borrower: Account,
    places: Places,
    staff: Account,
    code: str,
    kind: str,
    direction: str,
    author_earns: bool,
    target: int,
) -> None:
    db = owner.auth.db
    settings = owner.auth.settings
    subject, other = map(
        user_id, (owner, borrower) if author_earns else (borrower, owner)
    )
    for status in ("cancelled", "no_show"):
        await activity(
            owner, borrower, places, kind, status=status, direction=direction
        )
    for _ in range(target - 1):
        await activity(owner, borrower, places, kind, direction=direction)
    await award_badges(db, subject, settings)
    assert code not in {row.badge_code for row in await export_badges(db, subject)}

    listing, _ = await activity(owner, borrower, places, kind, direction=direction)
    if kind == "purchase":
        unfinished = Interaction(
            listing_id=listing.id,
            participant_id=user_id(staff),
            status="accepted",
            slot=None,
        )
        db.add(unfinished)
        await db.flush()
        assert (await badge_counts(db, subject, settings))[0][code] == target - 1
        unfinished.status = "cancelled"
        await db.flush()
    await award_badges(db, subject, settings)
    assert code in {row.badge_code for row in await export_badges(db, subject)}
    if code not in {"first_step", "reliable"}:
        assert (await badge_counts(db, other, settings))[0][code] == 0


@pytest.mark.parametrize(
    ("code", "kind", "target"),
    [
        ("organizer", "event", 3),
        ("ride_sharer", "ride", 5),
    ],
)
async def test_scheduled_award_threshold(  # noqa: PLR0913, PLR0917 - scenario inputs
    owner: Account,
    borrower: Account,
    places: Places,
    code: str,
    kind: str,
    target: int,
) -> None:
    db = owner.auth.db
    settings = owner.auth.settings
    subject = user_id(owner)
    for index in range(target - 1):
        listing, interaction = await activity(
            owner,
            borrower,
            places,
            kind,
            status="accepted",
        )
        db.add(mark(listing, interaction))
        if kind == "event":
            for i in range(1, settings.badge_organizer_attendees):
                attendee = await new_student(owner.auth, places, 100 * index + i)
                signup = Interaction(
                    listing_id=listing.id,
                    participant_id=user_id(attendee),
                    status="accepted",
                    slot=None,
                )
                db.add(signup)
                await db.flush()
                db.add(mark(listing, signup))
    listing, interaction = await activity(
        owner,
        borrower,
        places,
        kind,
        status="accepted",
        future=True,
    )
    db.add(mark(listing, interaction))
    if kind == "event":
        for i in range(settings.badge_organizer_attendees - 1):
            attendee = await new_student(owner.auth, places, 1000 + i)
            signup = Interaction(
                listing_id=listing.id,
                participant_id=user_id(attendee),
                status="accepted",
                slot=None,
            )
            db.add(signup)
            await db.flush()
            db.add(mark(listing, signup))
    await db.flush()
    assert (await badge_counts(db, subject, settings))[0][code] == target - 1
    await award_badges(db, subject, settings)
    assert code not in {row.badge_code for row in await export_badges(db, subject)}
    listing.event_starts_at = clock.now() - timedelta(days=2, hours=1)
    listing.event_ends_at = clock.now() - timedelta(days=2)
    listing.status = "cancelled"
    await db.flush()
    assert (await badge_counts(db, subject, settings))[0][code] == target - 1
    listing.status = "expired"
    await db.flush()
    await award_badges(db, subject, settings)
    assert code in {row.badge_code for row in await export_badges(db, subject)}


async def test_pair_cap_and_no_show_dispute(
    owner: Account,
    borrower: Account,
    places: Places,
) -> None:
    settings = owner.auth.settings.model_copy(update={"badge_reliable": 2})
    db = owner.auth.db
    subject = user_id(owner)
    limit = settings.rating_pair_monthly_limit
    for _ in range(limit + 1):
        await activity(
            owner, borrower, places, "skill", method=CompletionMethod.NO_MEETING
        )
    listing, missed = await activity(owner, borrower, places, "skill", status="no_show")
    no_show = NoShowMark(
        listing_id=listing.id,
        interaction_id=missed.id,
        subject_id=subject,
        status=NoShowStatus.COUNTED,
        reason="Missed the lesson",
    )
    db.add(no_show)
    await db.flush()
    counts, blocked = await badge_counts(db, subject, settings)
    assert counts["mentor"] == counts["reliable"] == limit
    assert blocked
    await award_badges(db, subject, settings)
    assert "reliable" not in {
        row.badge_code for row in await export_badges(db, subject)
    }
    no_show.status = NoShowStatus.DISPUTED
    no_show.disputed_at = clock.now()
    await db.flush()
    await award_badges(db, subject, settings)
    assert "reliable" in {row.badge_code for row in await export_badges(db, subject)}


async def test_worker_backfill_and_notification_preferences(
    owner: Account,
    borrower: Account,
    places: Places,
) -> None:
    db = owner.auth.db
    assert isinstance(db.bind, AsyncEngine)
    sessions = create_session_factory(db.bind)
    subject = user_id(owner)
    peer = user_id(borrower)
    db.add(
        NotificationSettings(
            user_id=peer,
            disabled_types=[BADGE_AWARDED],
            quiet_hours_start=owner.auth.settings.notification_quiet_hours_start,
            quiet_hours_end=owner.auth.settings.notification_quiet_hours_end,
        )
    )
    await activity(owner, borrower, places, "giveaway")
    await db.commit()
    job = JobInfo(
        UUID(int=1), BADGE_CHECK_TOPIC, {"users": [str(subject), str(peer)]}, 0
    )

    async def deliver() -> None:
        async with sessions.begin() as session:
            await check_delivered_badges(session, job)

    await asyncio.gather(deliver(), deliver())
    await deliver()
    assert await backfill_badges(sessions, owner.auth.settings) == 0
    for _ in range(4):
        await run_outbox(owner)
    assert (
        len(await export_badges(db, subject)) == len(await export_badges(db, peer)) == 1
    )
    notices = list(
        await db.scalars(select(Notification).where(Notification.type == BADGE_AWARDED))
    )
    assert [
        (notice.recipient_id, notice.params["badge_code"]) for notice in notices
    ] == [(subject, "first_step")]


async def test_backfill_awards_historical_badges(
    owner: Account,
    borrower: Account,
    places: Places,
) -> None:
    db = owner.auth.db
    assert isinstance(db.bind, AsyncEngine)
    sessions = create_session_factory(db.bind)
    await activity(owner, borrower, places, "giveaway")
    await db.commit()
    assert await backfill_badges(sessions, owner.auth.settings) == 2
    assert await backfill_badges(sessions, owner.auth.settings) == 0


async def test_profile_privacy_export_and_erasure(
    owner: Account,
    borrower: Account,
    staff: Account,
    places: Places,
) -> None:
    db = owner.auth.db
    subject = user_id(owner)
    await activity(owner, borrower, places, "giveaway")
    await award_badges(db, subject, owner.auth.settings)
    await db.commit()
    own = (await view(owner, owner, "ru")).json()
    assert [badge["name"] for badge in own["badges"]] == ["Первый шаг"]
    assert len(own["badge_progress"]) == 9
    for reader in (borrower, staff):
        visible = (await view(reader, owner)).json()
        assert [badge["name"] for badge in visible["badges"]] == ["First Step"]
        assert visible["badge_progress"] == []
    assert (await owner.auth.client.get(f"/api/v1/users/{subject}")).status_code == 401
    db.add(Block(blocker_id=user_id(borrower), blocked_id=subject))
    db.add(Block(blocker_id=subject, blocked_id=user_id(staff)))
    await db.commit()
    for reader in (borrower, staff):
        assert (await view(reader, owner)).json()["badges"] == []
    assert b'"badge_code":"first_step"' in await build_archive(db, subject, set())

    await dispatch_account_anonymized(
        db, AccountAnonymized(subject, owner.auth.settings)
    )
    account = await db.get(User, subject)
    assert account is not None
    account.anonymized_at = clock.now()
    await db.commit()
    assert await export_badges(db, subject) == []
    assert await award_badges(db, subject, owner.auth.settings) == 0


async def test_qr_completion_enqueues_badges(owner: Account, borrower: Account) -> None:
    await completed(owner, borrower)
    for _ in range(4):
        await run_outbox(owner)
    assert [
        row.badge_code for row in await export_badges(owner.auth.db, user_id(owner))
    ] == ["first_step"]
