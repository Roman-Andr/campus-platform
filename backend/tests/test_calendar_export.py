"""Calendar payload, subscription lifecycle and authorization on PostgreSQL."""

import asyncio
import hashlib
from datetime import UTC, datetime, timedelta
from uuid import UUID, uuid4

import httpx2
import time_machine
from icalendar import Calendar, Event
from sqlalchemy import select

from campus.core import clock
from campus.core.logging import redact
from campus.core.sentry import redact_event
from tests.test_events_signup import edit, event, signup
from tests.test_listing_waitlist import long_lived_test_access, queuer, settings
from tests.test_listings import auth, borrower, move, owner, places, request, staff
from tests.test_listings_skills import (
    accepted_lesson,
    propose,
    publish_skill,
    slot,
)
from tests.test_profile import Account, Places, moscow_profile
from tests.test_resource_booking import book, cancel, resource, start

__all__ = [
    "auth",
    "borrower",
    "long_lived_test_access",
    "owner",
    "places",
    "resource",
    "staff",
    "start",
]
SETTINGS_PATH = "/api/v1/me/calendar-feed"


async def manage(
    account: Account, method: str, *, key: str | None = None
) -> httpx2.Response:
    return await account.auth.client.request(
        method,
        SETTINGS_PATH,
        headers={**account.headers, "Idempotency-Key": key or str(uuid4())},
    )


async def feed_url(account: Account) -> str:
    result = await manage(account, "POST")
    assert result.status_code == 200, result.text
    return str(result.json()["url"])


def entries(response: httpx2.Response) -> dict[str, Event]:
    assert response.status_code == 200, response.text
    assert response.headers["Content-Type"] == "text/calendar; charset=utf-8"
    assert response.headers["Cache-Control"] == "private, no-store"
    calendar = Calendar.from_ical(response.content)
    assert calendar["VERSION"] == "2.0"
    events = [entry for entry in calendar.walk("VEVENT") if isinstance(entry, Event)]
    result = {str(entry["UID"]): entry for entry in events}
    assert len(result) == len(events)
    return result


async def test_rotation_replay_parallel_replacement_and_disable(
    owner: Account, borrower: Account
) -> None:
    from campus.modules.listings.models import CalendarFeed  # noqa: PLC0415

    client = owner.auth.client
    assert (await manage(owner, "GET")).json() == {"generation": None}
    assert (await client.post(SETTINGS_PATH, headers=owner.headers)).status_code == 400
    key = str(uuid4())
    first, replay = await asyncio.gather(
        *(manage(owner, "POST", key=key) for _ in range(2))
    )
    assert first.status_code == replay.status_code == 200
    assert first.json() == replay.json()
    assert "true" in [
        reply.headers.get("Idempotent-Replayed") for reply in (first, replay)
    ]
    first_url = first.json()["url"]
    token = first_url.rsplit("/", 1)[-1].removesuffix(".ics")
    assert len(token) >= 22
    digest = await owner.auth.db.scalar(
        select(CalendarFeed.token_digest).where(
            CalendarFeed.user_id == UUID(owner.tokens["user"]["id"])
        )
    )
    assert digest == hashlib.sha256(token.encode()).digest()
    assert (await manage(borrower, "GET")).json() == {"generation": None}
    assert (
        entries(await client.get(first_url, headers={"X-Client-Version": "external"}))
        == {}
    )

    a, b = await asyncio.gather(*(manage(owner, "POST") for _ in range(2)))
    assert a.status_code == b.status_code == 200
    assert a.json()["url"] != b.json()["url"]
    valid = (await manage(owner, "GET")).json()["generation"]
    assert valid in (a.json()["generation"], b.json()["generation"])
    for issued in (first, a, b):
        result = await client.get(issued.json()["url"])
        if issued.json()["generation"] == valid:
            assert entries(result) == {}
        else:
            assert result.status_code == 404
            assert result.headers["Content-Type"] == "application/problem+json"
            assert result.headers["Cache-Control"] == "private, no-store"

    disable_key = str(uuid4())
    assert (await manage(owner, "DELETE", key=disable_key)).status_code == 204
    assert (await manage(owner, "DELETE", key=disable_key)).headers[
        "Idempotent-Replayed"
    ] == "true"
    assert (await manage(owner, "GET")).json() == {"generation": None}
    assert (await client.get(a.json()["url"])).status_code == 404
    assert (await client.get(b.json()["url"])).status_code == 404


async def test_event_feed_scope_reschedule_and_cancellation_retention(
    owner: Account, borrower: Account, places: Places
) -> None:
    client = owner.auth.client
    settings(owner, calendar_cancellation_retention=timedelta(days=1))
    outsider = await queuer(owner.auth, places, 1)
    listing = await event(
        owner, title="Открытая лекция, зал № 2", description="private@example.edu"
    )
    other = await event(outsider)
    assert (await signup(borrower, listing)).json()["result"] == "registered"
    assert (await signup(outsider, listing, queue=True)).json()["result"] == "queued"
    owner_url, borrower_url, outsider_url = await asyncio.gather(
        feed_url(owner), feed_url(borrower), feed_url(outsider)
    )
    uid = f"{listing['id']}@campus"
    assert set(entries(await client.get(owner_url))) == {uid}
    assert set(entries(await client.get(outsider_url))) == {f"{other['id']}@campus"}
    old = entries(await client.get(borrower_url))[uid]
    assert str(old["SUMMARY"]) == listing["title"]
    assert str(old["LOCATION"]) == listing["event_location"]
    assert "private@example.edu" not in old.to_ical().decode()
    assert "ATTENDEE" not in old
    assert str(old["URL"]).endswith(f"/#/listings/{listing['id']}")

    later = clock.now().replace(microsecond=0) + timedelta(days=4)
    changed = await edit(
        owner,
        listing,
        starts_at=later.isoformat(),
        ends_at=(later + timedelta(hours=1)).isoformat(),
    )
    assert changed.status_code == 200, changed.text
    updated = entries(await client.get(borrower_url))[uid]
    assert updated.decoded("DTSTART") == later.astimezone(UTC)
    assert int(str(updated["SEQUENCE"])) > int(str(old["SEQUENCE"]))
    assert updated.decoded("LAST-MODIFIED") >= old.decoded("LAST-MODIFIED")

    cancelled = await request(
        owner, "POST", f"/{listing['id']}/cancel", {"reason": "Room closed"}
    )
    assert cancelled.status_code == 200, cancelled.text
    for url in (owner_url, borrower_url):
        entry = entries(await client.get(url))[uid]
        assert entry["STATUS"] == "CANCELLED"
        assert int(str(entry["SEQUENCE"])) > int(str(updated["SEQUENCE"]))
        assert "Room closed" not in entry.to_ical().decode()
    with time_machine.travel(clock.now() + timedelta(days=1, seconds=1), tick=False):
        assert entries(await client.get(owner_url)) == {}
        assert entries(await client.get(borrower_url)) == {}


async def test_withdrawal_and_rejoining_keep_one_event_uid(
    owner: Account, borrower: Account
) -> None:
    listing = await event(owner)
    result = await signup(borrower, listing)
    assert result.status_code == 200, result.text
    url = await feed_url(borrower)
    uid = f"{listing['id']}@campus"
    client = borrower.auth.client
    previous = entries(await client.get(url))[uid]
    cancelled = await move(borrower, listing, result.json()["interaction"], "cancelled")
    assert cancelled.status_code == 200, cancelled.text
    tombstone = entries(await client.get(url))[uid]
    assert tombstone["STATUS"] == "CANCELLED"
    assert int(str(tombstone["SEQUENCE"])) > int(str(previous["SEQUENCE"]))
    assert (await signup(borrower, listing)).json()["result"] == "registered"
    restored = entries(await client.get(url))[uid]
    assert restored["STATUS"] == "CONFIRMED"
    assert int(str(restored["SEQUENCE"])) > int(str(tombstone["SEQUENCE"]))


async def test_booking_calendar_scope_status_and_retention(
    owner: Account, borrower: Account, staff: Account, resource: str, start: datetime
) -> None:
    settings(owner, calendar_cancellation_retention=timedelta(days=1))
    created = await book(borrower, resource, start, count=2)
    assert created.status_code == 201, created.text
    booking_id = created.json()["id"]
    other = await book(owner, resource, start + timedelta(hours=1))
    assert other.status_code == 201, other.text
    uid = f"booking-{booking_id}@campus"
    other_uid = f"booking-{other.json()['id']}@campus"
    path = f"/api/v1/me/resource-bookings/{booking_id}.ics"
    borrower_url, owner_url = await asyncio.gather(feed_url(borrower), feed_url(owner))
    client = borrower.auth.client
    headers = {"Accept-Language": "en"}

    subscribed = entries(await client.get(borrower_url, headers=headers))
    assert set(subscribed) == {uid}
    assert set(entries(await client.get(owner_url))) == {other_uid}
    active = subscribed[uid]
    assert active["SUMMARY"] == "Meeting room"
    assert active["STATUS"] == "CONFIRMED"
    assert active.decoded("DTSTART") == start
    assert active.decoded("DTEND") == start + timedelta(hours=1)
    assert str(active["URL"]).endswith("/#/my/resource-bookings")
    assert "ATTENDEE" not in active

    assert (await client.get(path)).status_code == 401
    for account in (owner, staff):
        denied = await client.get(path, headers=account.headers)
        assert denied.status_code == 404
        assert denied.headers["Content-Type"] == "application/problem+json"
        assert denied.headers["Cache-Control"] == "private, no-store"
    download = await client.get(path, headers={**borrower.headers, **headers})
    assert download.headers["Content-Disposition"] == (
        'attachment; filename="campus-booking.ics"'
    )
    assert entries(download)[uid].to_ical() == active.to_ical()

    cancelled = await cancel(borrower, created)
    assert cancelled.status_code == 200, cancelled.text
    tombstone = entries(await client.get(borrower_url))[uid]
    assert tombstone["STATUS"] == "CANCELLED"
    assert int(str(tombstone["SEQUENCE"])) > int(str(active["SEQUENCE"]))
    assert tombstone.decoded("LAST-MODIFIED") >= active.decoded("LAST-MODIFIED")
    assert tombstone.decoded("DTSTART") == active.decoded("DTSTART")
    assert tombstone.decoded("DTEND") == active.decoded("DTEND")
    assert set(entries(await client.get(owner_url))) == {other_uid}
    with time_machine.travel(clock.now() + timedelta(days=1, seconds=1), tick=False):
        assert entries(await client.get(borrower_url)) == {}
        assert set(entries(await client.get(owner_url))) == {other_uid}


async def test_single_event_respects_card_visibility(
    owner: Account, borrower: Account, staff: Account, places: Places
) -> None:
    client = owner.auth.client
    remote = await queuer(owner.auth, places, 2)
    assert (
        await remote.put(
            moscow_profile(
                places,
                city_id=str(places.perm),
                dormitory_id=str(places.perm_dormitory),
                faculty_id=str(places.perm_faculty),
            )
        )
    ).status_code == 200
    listing = await event(owner, audience="students")
    path = f"/api/v1/events/{listing['id']}.ics"
    assert (await client.get(path)).status_code == 401
    for account in (owner, borrower):
        response = await client.get(path, headers=account.headers)
        assert set(entries(response)) == {f"{listing['id']}@campus"}
        assert (
            response.headers["Content-Disposition"]
            == 'attachment; filename="campus-event.ics"'
        )
    for account in (staff, remote):
        denied = await client.get(path, headers=account.headers)
        assert denied.status_code == 404
        assert denied.headers["Content-Type"] == "application/problem+json"
    community = await event(owner, audience="community")
    resource = await client.get(
        f"/api/v1/events/{community['id']}.ics", headers=staff.headers
    )
    assert set(entries(resource)) == {f"{community['id']}@campus"}


async def test_lesson_calendar_uses_only_confirmed_time_and_checks_both_parties(
    owner: Account, borrower: Account, staff: Account
) -> None:
    client = owner.auth.client
    listing, interaction = await accepted_lesson(owner, borrower, audience="community")
    path = f"/api/v1/listings/{listing['id']}/interactions/{interaction['id']}.ics"
    uid = f"{interaction['id']}@campus"
    assert (await client.get(path)).status_code == 401
    assert (await client.get(path, headers=staff.headers)).status_code == 403
    urls = await asyncio.gather(feed_url(owner), feed_url(borrower), feed_url(staff))
    pending = await publish_skill(owner, audience="community")
    pending_result = await propose(
        staff,
        pending,
        [slot(clock.now() + timedelta(days=1)), slot(clock.now() + timedelta(days=2))],
    )
    assert pending_result.status_code == 201, pending_result.text
    pending_id = pending_result.json()["id"]
    pending_path = f"/api/v1/listings/{pending['id']}/interactions/{pending_id}.ics"
    assert (await client.get(pending_path, headers=staff.headers)).status_code == 404
    first = None
    for account, url in zip((owner, borrower), urls[:2], strict=True):
        single = entries(await client.get(path, headers=account.headers))
        assert set(single) == {uid}
        first = entries(await client.get(url))[uid]
        assert single[uid].to_ical() == first.to_ical()
        assert str(first["URL"]).endswith(
            f"/listings/{listing['id']}/interactions/{interaction['id']}"
        )
    assert entries(await client.get(urls[2])) == {}
    assert first is not None

    later = clock.now().replace(microsecond=0) + timedelta(days=3)
    meeting_path = (
        path.removeprefix("/api/v1/listings").removesuffix(".ics") + "/meeting"
    )
    proposal = await request(owner, "POST", meeting_path + "/proposals", slot(later))
    assert proposal.status_code == 200, proposal.text
    assert entries(await client.get(urls[1]))[uid].decoded("DTSTART") == first.decoded(
        "DTSTART"
    )
    agreed = await request(
        borrower,
        "POST",
        meeting_path + "/accept",
        {"version": proposal.json()["version"]},
    )
    assert agreed.status_code == 200, agreed.text
    moved = entries(await client.get(urls[1]))[uid]
    assert moved.decoded("DTSTART") == later.astimezone(UTC)
    assert int(str(moved["SEQUENCE"])) > int(str(first["SEQUENCE"]))

    cancelled = await move(borrower, listing, interaction, "cancelled")
    assert cancelled.status_code == 200, cancelled.text
    tombstone = entries(await client.get(urls[1]))[uid]
    assert tombstone["STATUS"] == "CANCELLED"
    assert int(str(tombstone["SEQUENCE"])) > int(str(moved["SEQUENCE"]))


def test_feed_credential_is_redacted_in_logs_and_reported_request_urls() -> None:
    path = "/api/v1/calendar/secret-token.ics"
    url = "https://campus.test" + path
    assert redact(path) == "/api/v1/calendar/[redacted]"
    event_report = redact_event({"request": {"url": url}}, {})
    assert (
        event_report["request"]["url"]
        == "https://campus.test/api/v1/calendar/[redacted]"
    )
