"""Weekly digest schedule, visibility, delivery and settings on PostgreSQL."""

import asyncio
from collections.abc import Iterator
from datetime import UTC, date, datetime, time, timedelta
from email.message import EmailMessage
from typing import Any
from uuid import UUID, uuid4

import pytest
import time_machine
from pydantic import AnyHttpUrl
from sqlalchemy import delete, select, update
from sqlalchemy.ext.asyncio import AsyncEngine

from campus.core import clock
from campus.core.config import Settings
from campus.core.db import create_session_factory
from campus.core.jobs import JobInfo
from campus.core.outbox import OutboxMessage
from campus.modules.identity import AccountBlock, User, UserEmail
from campus.modules.listings import Listing, ListingStatus
from campus.modules.notifications import WEEKLY_DIGEST
from campus.modules.notifications.delivery import persist_notifications
from campus.modules.publications import ForumSection, PostStatus, PublicationComment
from campus.modules.weekly_digest.email import ONE_CLICK, signature, unsubscribe_path
from campus.modules.weekly_digest.models import WeeklyDigest
from campus.modules.weekly_digest.schedule import (
    EMAIL_TOPIC,
    due_week,
    generate_weekly_digests,
)
from tests.affiliation_helpers import account_id, confirm_areas
from tests.test_events_signup import event
from tests.test_forum import FORUM, comment, topic
from tests.test_identity import Auth
from tests.test_listing_purchase import publish_purchase
from tests.test_listings import auth, borrower, owner, places, staff
from tests.test_notification_settings import get_settings, patch_settings
from tests.test_notifications import drain, feed, realtime
from tests.test_profile import Account, Places, moscow_profile

__all__ = ["auth", "borrower", "owner", "places", "realtime", "staff"]

MONDAY = datetime(2026, 12, 7, 4, tzinfo=UTC)
WEEK = date(2026, 12, 7)
MOSCOW_DUE = MONDAY + timedelta(hours=3)


@pytest.fixture(autouse=True)
def travel() -> Iterator[time_machine.Traveller]:
    with time_machine.travel(MONDAY, tick=False) as coordinates:
        yield coordinates


@pytest.fixture
def digest_settings(auth: Auth, monkeypatch: pytest.MonkeyPatch) -> Settings:
    settings = auth.settings.model_copy(
        update={
            "weekly_digest_web_url": AnyHttpUrl("https://campus.example"),
            "smtp_host": "smtp.example",
            "access_token_ttl": timedelta(days=3),
        }
    )
    auth.settings = auth.app.state.settings = settings
    monkeypatch.setattr(
        "campus.modules.weekly_digest.email.get_settings", lambda: settings
    )
    return settings


def test_local_week_with_custom_day_and_dst_gap() -> None:
    settings = Settings(weekly_digest_weekday=6, weekly_digest_time=time(2, 30))
    # Sunday, March 29, 02:30 never occurs in Paris.
    after_gap = datetime(2026, 3, 29, 4, tzinfo=UTC)
    assert due_week(after_gap, "Europe/Paris", settings) is None
    assert due_week(after_gap, "Europe/Moscow", settings) == date(2026, 3, 23)


async def test_two_city_times_and_parallel_dispatch(  # noqa: PLR0913, PLR0917
    travel: time_machine.Traveller,
    auth: Auth,
    digest_settings: Settings,
    owner: Account,
    borrower: Account,
    places: Places,
    engine: AsyncEngine,
) -> None:
    assert (
        await borrower.put(
            moscow_profile(
                places,
                city_id=str(places.perm),
                dormitory_id=str(places.perm_dormitory),
                faculty_id=str(places.perm_faculty),
            )
        )
    ).status_code == 200
    await event(owner)
    await event(borrower)
    sessions = create_session_factory(engine)

    async def recipients() -> set[UUID]:
        return set(await auth.db.scalars(select(WeeklyDigest.user_id)))

    await generate_weekly_digests(sessions, digest_settings)
    assert await recipients() == set()
    travel.shift(timedelta(hours=1))
    await generate_weekly_digests(sessions, digest_settings)
    assert await recipients() == {account_id(borrower)}
    travel.move_to(MOSCOW_DUE - timedelta(seconds=1))
    await generate_weekly_digests(sessions, digest_settings)
    assert await recipients() == {account_id(borrower)}
    travel.move_to(MOSCOW_DUE)
    await asyncio.gather(
        *(generate_weekly_digests(sessions, digest_settings) for _ in range(3))
    )
    travel.shift(timedelta(days=1))
    await generate_weekly_digests(sessions, digest_settings)
    assert await recipients() == {account_id(borrower), account_id(owner)}
    digests = (await auth.db.scalars(select(WeeklyDigest))).all()
    assert len(digests) == 2
    assert {row.week_start for row in digests} == {WEEK}
    deliveries = (
        await auth.db.scalars(
            select(OutboxMessage).where(
                OutboxMessage.topic.in_(("notifications.send", EMAIL_TOPIC))
            )
        )
    ).all()
    assert sum(job.topic == EMAIL_TOPIC for job in deliveries) == 2
    assert sum(job.payload.get("type") == WEEKLY_DIGEST for job in deliveries) == 2


@pytest.mark.parametrize(
    "sections_created_at",
    [MONDAY - timedelta(days=1), MONDAY + timedelta(days=1)],
    ids=["migration-before-clock", "migration-after-clock"],
)
async def test_selection_and_live_owner_only_scope(  # noqa: PLR0913, PLR0917
    travel: time_machine.Traveller,
    auth: Auth,
    digest_settings: Settings,
    owner: Account,
    borrower: Account,
    places: Places,
    engine: AsyncEngine,
    sections_created_at: datetime,
) -> None:
    await auth.db.execute(
        update(ForumSection)
        .where(ForumSection.dormitory_id.is_(None), ForumSection.faculty_id.is_(None))
        .values(created_at=sections_created_at)
    )
    await confirm_areas(owner)
    await confirm_areas(borrower)
    visible = await event(borrower, title="Open event", visibility="faculty")
    university = await event(borrower, title="University event")
    cancelled = await event(borrower, title="Cancelled event")
    past_at = MONDAY + timedelta(minutes=30)
    await event(
        borrower,
        title="Past event",
        starts_at=past_at.isoformat(),
        ends_at=(past_at + timedelta(hours=1)).isoformat(),
    )
    purchase = await publish_purchase(borrower, visibility="dormitory")
    expired = await publish_purchase(
        borrower, collection_deadline=(MONDAY + timedelta(hours=2)).isoformat()
    )
    dorm = ForumSection(name="Dorm", name_ru="Общежитие", dormitory_id=places.dubki)
    auth.db.add(dorm)
    await auth.db.commit()
    dorm_topic = await topic(borrower, str(dorm.id), title="Popular thread")
    hidden_reply = await comment(owner, f"{FORUM}/topics/{dorm_topic}")
    await comment(borrower, f"{FORUM}/topics/{dorm_topic}")
    general = await auth.db.scalar(
        select(ForumSection).where(
            ForumSection.name == "Study",
            ForumSection.dormitory_id.is_(None),
            ForumSection.faculty_id.is_(None),
        )
    )
    assert general is not None
    general_topic = await topic(borrower, str(general.id), title="General thread")
    await comment(owner, f"{FORUM}/topics/{general_topic}")
    await auth.db.execute(
        update(PublicationComment)
        .where(PublicationComment.id == UUID(hidden_reply["id"]))
        .values(status=PostStatus.HIDDEN, hide_source="moderator")
    )
    await auth.db.execute(
        update(Listing)
        .where(Listing.id == UUID(cancelled["id"]))
        .values(status=ListingStatus.CANCELLED)
    )
    await auth.db.execute(
        update(Listing)
        .where(Listing.id == UUID(university["id"]))
        .values(visibility="university")
    )
    await auth.db.commit()

    travel.move_to(MOSCOW_DUE)
    await generate_weekly_digests(create_session_factory(engine), digest_settings)
    row = await auth.db.scalar(
        select(WeeklyDigest).where(WeeklyDigest.user_id == account_id(owner))
    )
    assert row is not None
    assert row.event_ids == [UUID(visible["id"])]
    assert row.purchase_ids == [UUID(purchase["id"])]
    assert UUID(expired["id"]) not in row.purchase_ids
    assert row.topic_ids == [UUID(dorm_topic)]

    path = f"/api/v1/digest/{row.id}"
    response = await auth.client.get(path, headers=owner.headers)
    assert response.status_code == 200, response.text
    assert response.json()["topics"] == [
        {"id": dorm_topic, "title": "Popular thread", "replies": 1}
    ]
    assert (await auth.client.get(path, headers=borrower.headers)).status_code == 404
    assert (await auth.client.get(path)).status_code == 401

    updated = await owner.put(moscow_profile(places, dormitory_id=None))
    assert updated.status_code == 200, updated.text
    await auth.db.execute(
        update(Listing)
        .where(Listing.id == UUID(visible["id"]))
        .values(status=ListingStatus.HIDDEN)
    )
    await auth.db.commit()
    current = (await auth.client.get(path, headers=owner.headers)).json()
    assert current["events"] == current["purchases"] == current["topics"] == []

    queued = await auth.db.scalar(
        select(OutboxMessage).where(
            OutboxMessage.topic == "notifications.send",
            OutboxMessage.payload["event_id"].astext == str(row.id),
        )
    )
    assert queued is not None
    await persist_notifications(
        auth.db, JobInfo(queued.id, queued.topic, queued.payload, 1)
    )
    await auth.db.commit()
    assert not any(
        item["type"] == WEEKLY_DIGEST for item in (await feed(owner))["items"]
    )


async def test_mail_preferences_and_public_unsubscribe(  # noqa: PLR0913, PLR0917
    travel: time_machine.Traveller,
    auth: Auth,
    digest_settings: Settings,
    owner: Account,
    borrower: Account,
    staff: Account,
    engine: AsyncEngine,
    realtime: list[Any],
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    sent: list[EmailMessage] = []

    async def capture(_settings: Settings, message: EmailMessage) -> None:
        sent.append(message)

    monkeypatch.setattr("campus.modules.weekly_digest.email.send_message", capture)
    await event(owner, audience="community", title="<Concert & friends>")
    assert (
        await patch_settings(
            owner, {"digest_in_app": False, "digest_email_locale": "en"}
        )
    ).status_code == 200
    assert (await patch_settings(borrower, {"digest_email": False})).status_code == 200
    travel.move_to(MOSCOW_DUE)
    await generate_weekly_digests(create_session_factory(engine), digest_settings)
    await drain(engine, auth)

    assert len(sent) == 2
    assert any(user_id == account_id(borrower) for user_id, _, _ in realtime)
    mail = next(
        message for message in sent if message["To"] == owner.tokens["user"]["email"]
    )
    russian = next(
        message for message in sent if message["To"] == staff.tokens["user"]["email"]
    )
    assert str(russian["Subject"]) == "Еженедельный дайджест Кампуса"
    assert str(mail["Subject"]) == "Weekly campus digest"
    assert str(mail["List-Unsubscribe-Post"]) == ONE_CLICK
    text = mail.get_body(preferencelist=("plain",))
    html = mail.get_body(preferencelist=("html",))
    assert text is not None
    assert "https://campus.example/#/listings/" in text.get_content()
    assert html is not None
    assert "&lt;Concert &amp; friends&gt;" in html.get_content()
    assert not any(
        item["type"] == WEEKLY_DIGEST for item in (await feed(owner))["items"]
    )
    assert (
        sum(item["type"] == WEEKLY_DIGEST for item in (await feed(borrower))["items"])
        == 1
    )

    row = await auth.db.scalar(
        select(WeeklyDigest).where(WeeklyDigest.user_id == account_id(owner))
    )
    assert row is not None
    token = signature(digest_settings, row.id)
    path = unsubscribe_path(row.id, token)
    assert str(mail["List-Unsubscribe"]) == f"<https://campus.example{path}>"
    assert (await auth.client.get(path)).status_code == 200
    assert (await get_settings(owner))["digest_email"] is True
    invalid = await auth.client.post(path + "x", data={"List-Unsubscribe": "One-Click"})
    assert invalid.status_code == 404
    assert (
        await auth.client.post(path, data={"List-Unsubscribe": "bad"})
    ).status_code == 422
    for response in await asyncio.gather(
        auth.client.post(path, data={"List-Unsubscribe": "One-Click"}),
        auth.client.post(path, files={"List-Unsubscribe": (None, "One-Click")}),
    ):
        assert response.status_code == 200, response.text
    prefs = await get_settings(owner)
    assert prefs["digest_email"] is False
    assert prefs["digest_in_app"] is False
    assert prefs["version"] == 2
    assert (await get_settings(staff))["digest_email"] is True


@pytest.mark.parametrize("reason", ["blocked", "deleting", "unverified", "empty"])
async def test_ineligible_or_empty_gives_no_delivery(  # noqa: PLR0913, PLR0917
    travel: time_machine.Traveller,
    auth: Auth,
    digest_settings: Settings,
    owner: Account,
    engine: AsyncEngine,
    reason: str,
) -> None:
    id_ = account_id(owner)
    if reason != "empty":
        await event(owner)
    match reason:
        case "blocked":
            auth.db.add(
                AccountBlock(
                    user_id=id_, actor_id=id_, decision_id=uuid4(), reason="Blocked"
                )
            )
        case "deleting":
            await auth.db.execute(
                update(User).where(User.id == id_).values(deletion_due_at=clock.now())
            )
        case "unverified":
            await auth.db.execute(delete(UserEmail).where(UserEmail.user_id == id_))
    await auth.db.commit()
    travel.move_to(MOSCOW_DUE)
    await generate_weekly_digests(create_session_factory(engine), digest_settings)
    rows = (await auth.db.scalars(select(OutboxMessage))).all()
    assert not any(
        row.topic == EMAIL_TOPIC or row.payload.get("type") == WEEKLY_DIGEST
        for row in rows
    )
