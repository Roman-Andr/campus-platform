"""Prepare and verify the trial on the stand, using its installed backend."""

import argparse
import asyncio
import json
import os
from collections import Counter, defaultdict
from datetime import timedelta
from pathlib import Path
from uuid import UUID, uuid4, uuid7

from campus.core import clock
from campus.core.config import get_settings
from campus.core.db import create_engine, create_session_factory
from campus.core.deadlines import Deadline, schedule_deadline
from campus.core.web.auth import Principal
from campus.modules import chat, identity, listings, university
from campus.modules.identity.annual_status import _eligible_accounts
from campus.modules.identity.api import issue_tokens
from campus.modules.identity.consents import (
    REQUIRED,
    current_documents,
    record_decision,
)
from campus.seed.sample import guard_database
from campus.seed.sample_accounts import EMAIL_DOMAIN, Account
from campus.seed.sample_listings import LOAD_EVENT_TITLE, Example, Snapshot, add_listing
from campus.seed.sample_rows import Rows
from campus.seed.sample_verify import SampleError
from plan import DEADLINE_THRESHOLD, GAP_SECONDS, RESULTS, Load, save, write_schedule
from sqlalchemy import func, select
from sqlalchemy.exc import SQLAlchemyError

SEARCH_TITLE = "Campus bicycles Велосипеды кампуса"


async def student_access_errors(session, settings, actors, authors, through):
    """Check both sides of each scenario against the scheduled local cutoff."""
    city = university.City
    user = identity.User
    zones = set(await session.scalars(select(city.timezone).distinct()))
    zones.add(settings.notification_default_timezone)
    # A deferred transition can leave the last administrator a student even
    # though their confirmation has lapsed. Check the job's predicate too.
    eligible = set(
        await session.scalars(
            select(user.id)
            .outerjoin(city, city.id == user.city_id)
            .where(
                user.id.in_(actors | authors),
                user.account_type == "student",
                user.anonymized_at.is_(None),
                ~_eligible_accounts(settings, through, zones, reminders=False),
            )
        )
    )
    errors = []
    for group, expected in (("participants", actors), ("listing authors", authors)):
        missing = expected - eligible
        if missing:
            errors.append(
                f"{len(missing)} load {group} missing active student status "
                "or annual confirmation for the trial window"
            )
    return errors


async def student_fixtures(session, load):
    user = identity.User
    students = list(
        await session.scalars(
            select(user)
            .where(
                user.account_type == "student",
                user.id.not_in(select(identity.RoleAssignment.user_id)),
                user.id.not_in(select(identity.Block.blocker_id)),
                user.id.not_in(select(identity.Block.blocked_id)),
            )
            .order_by(user.email)
        )
    )
    accounts = {
        row.id: Account(
            row.id, row.city_id, row.faculty_id, row.dormitory_id, "student"
        )
        for row in students
    }
    pairs = []
    matched = set()
    for dialog in await session.scalars(
        select(chat.Chat)
        .where(chat.Chat.kind == chat.PERSONAL_KIND)
        .order_by(chat.Chat.id)
    ):
        left, right = dialog.user_low_id, dialog.user_high_id
        if (
            left not in accounts
            or right not in accounts
            or matched.intersection((left, right))
        ):
            continue
        linked = dialog.listing_id is not None or dialog.interaction_id is not None
        if not await listings.can_contact(session, left, right, linked=linked):
            if not await listings.can_contact(session, right, left, linked=linked):
                continue
            left, right = right, left
        # The write plan sends from the first account to its online peer.
        pairs.append((left, right, dialog.id))
        matched.update((left, right))
        if len(pairs) * 2 == load.connections:
            break
    if len(pairs) * 2 != load.connections:
        raise SampleError("too few separate student dialogs for the socket target")
    return accounts, pairs


async def prepare(session, settings, load, source_commit):
    if settings.release != source_commit:
        raise SampleError("CAMPUS_RELEASE must match the recorded stand commit")
    now = clock.now()
    total, synthetic = (
        await session.execute(
            select(
                func.count(),
                func.count().filter(identity.User.email.endswith("@" + EMAIL_DOMAIN)),
            )
        )
    ).one()
    if (total, synthetic) != (load.accounts, load.accounts):
        raise SampleError("account count must match the all-synthetic dataset")
    if await session.scalar(select(identity.Session.id).limit(1)) is not None:
        raise SampleError("prepare requires a fresh sample without sessions")
    accounts, pairs = await student_fixtures(session, load)
    peak = (
        await session.scalars(
            select(listings.Listing).where(listings.Listing.title == LOAD_EVENT_TITLE)
        )
    ).one()
    contenders = [
        student.id
        for student in accounts.values()
        if student.city == peak.city_id and student.id != peak.author_id
    ][: load.burst_users]
    if len(contenders) != load.burst_users or not 0 < peak.event_capacity < len(
        contenders
    ):
        raise SampleError("need enough eligible students and a smaller peak capacity")
    if peak.event_starts_at <= now:
        raise SampleError("the peak event has already started")
    by_city = defaultdict(list)
    for student in accounts.values():
        by_city[student.city].append(student)
    category = await session.scalar(
        select(listings.Category.id).where(listings.Category.code == "other")
    )
    phase = min(settings.listing_lifetime, timedelta(hours=1)) / 16
    rows = Rows()
    authors = {peak.author_id}

    def listing(kind, reader):
        owner = next(
            person for person in by_city[reader.city] if person.id != reader.id
        )
        authors.add(owner.id)
        entry = Snapshot(
            uuid7(),
            Example(kind),
            owner,
            reader,
            now - phase,
            now,
            now + timedelta(days=2),
            phase,
        )
        add_listing(rows, entry, category, settings, 0)
        return entry.id

    reads = {}
    for actor in {actor for pair in pairs for actor in pair[:2]}:
        reader = accounts[actor]
        if reader.city not in reads:
            reads[reader.city] = listing("help", reader)

    writes = []
    for index, (kind, writer) in enumerate(write_schedule(load)):
        actor, peer, dialog = pairs[writer]
        if kind == "message":
            target = dialog
        else:
            target = listing(
                {"reserve": "giveaway", "respond": "help", "signup": "event"}[kind],
                accounts[actor],
            )
        writes.append(
            {"operation": kind, "actor": actor, "peer": peer, "target": target}
        )
        if index % 200 == 199:
            await rows.flush(session)

    probes = [
        listing("giveaway", accounts[pairs[0][0]]) for _ in range(load.deadline_probes)
    ]
    await rows.flush(session)
    for identifier in reads.values():
        card = await session.get(listings.Listing, identifier)
        card.title = SEARCH_TITLE

    tokens = {}
    await identity.seed_documents(session)
    required_documents = [
        document
        for document in await current_documents(session)
        if document.kind in REQUIRED
    ]
    actors = dict.fromkeys([actor for pair in pairs for actor in pair[:2]] + contenders)
    for actor in actors:
        user = await session.get(identity.User, actor)
        device = identity.Session(
            user_id=actor,
            device_id=uuid4(),
            device_name="Campus load trial",
            platform="android",
        )
        session.add(device)
        await session.flush()
        for document in required_documents:
            await record_decision(
                session, Principal(actor, device.id), document, accepted=True
            )
        tokens[str(actor)] = (
            await issue_tokens(session, device, user, settings, now=now)
        ).access_token

    now_scheduled = clock.now()
    start = now_scheduled + timedelta(
        seconds=load.setup_seconds + load.warmup_seconds + GAP_SECONDS
    )
    token_window = timedelta(seconds=load.duration_seconds + 90)
    if now + settings.access_token_ttl <= start + token_window:
        raise SampleError(
            "access token TTL does not cover setup, measurement and burst"
        )
    socket_window = timedelta(
        seconds=load.setup_seconds
        + load.warmup_seconds
        + GAP_SECONDS
        + load.duration_seconds
        + 10
    )
    if (
        min(
            settings.centrifugo_connection_token_ttl,
            settings.centrifugo_subscription_token_ttl,
        )
        <= socket_window
    ):
        raise SampleError(
            "realtime token TTLs must cover setup, warmup and measurement"
        )

    for index, identifier in enumerate(probes, start=1):
        probe = await session.get(listings.Listing, identifier)
        probe.title = "Synthetic load deadline probe"
        due = start + timedelta(
            seconds=2 + (load.duration_seconds - 65) * index / len(probes)
        )
        probe.expires_at = due
        await schedule_deadline(
            session,
            "listing.expire",
            due,
            {"listing_id": str(identifier)},
            key=f"listing:{identifier}",
        )

    errors = await student_access_errors(
        session, settings, set(actors), authors, start + token_window
    )
    if errors:
        raise SampleError(". ".join(errors))

    manifest = {
        "commit": source_commit,
        "release": settings.release,
        "load": vars(load),
        "start": start.timestamp(),
        "peak": peak.id,
        "capacity": peak.event_capacity,
        "contenders": contenders,
        "pairs": pairs,
        "authors": sorted(authors),
        "reads": {
            str(actor): reads[accounts[actor].city]
            for pair in pairs
            for actor in pair[:2]
        },
        "writes": writes,
        "probes": probes,
    }
    return manifest, tokens


async def verify(session, settings, manifest, burst):
    peak_id = UUID(manifest["peak"])
    peak = await session.get(listings.Listing, peak_id)
    interactions = (
        await session.execute(
            select(
                listings.Interaction.participant_id, listings.Interaction.status
            ).where(listings.Interaction.listing_id == peak_id)
        )
    ).all()
    queue = (
        await session.execute(
            select(
                listings.WaitlistEntry.participant_id, listings.WaitlistEntry.status
            ).where(listings.WaitlistEntry.listing_id == peak_id)
        )
    ).all()
    replies = {row["actor"]: row["result"] for row in burst}
    expected = set(manifest["contenders"])
    registered = {actor for actor, result in replies.items() if result == "registered"}
    queued = {actor for actor, result in replies.items() if result == "queued"}
    actors = expected | {actor for pair in manifest["pairs"] for actor in pair[:2]}
    if not manifest.get("authors"):
        raise SampleError("missing load listing authors, prepare a new trial")
    errors = await student_access_errors(
        session,
        settings,
        {UUID(actor) for actor in actors},
        {UUID(author) for author in manifest["authors"]},
        clock.now(),
    )
    if (
        len(burst) != len(expected)
        or set(replies) != expected
        or not set(replies.values()).issubset(RESULTS)
        or any(not row["replay_match"] for row in burst)
    ):
        errors.append(
            "burst responses or replays do not match the configured participants"
        )
    if (
        len(interactions) != len(registered)
        or {str(actor) for actor, _ in interactions} != registered
        or any(status != "accepted" for _, status in interactions)
        or peak.event_registered != peak.event_capacity
        or peak.event_registered != manifest["capacity"]
        or peak.event_registered != len(interactions)
    ):
        errors.append(
            "registration rows are duplicated, missing, or inconsistent with capacity"
        )
    if (
        len(queue) != len(queued)
        or {str(actor) for actor, _ in queue} != queued
        or any(status != "waiting" for _, status in queue)
        or registered & queued
    ):
        errors.append("queue rows are duplicated or do not match the API outcomes")

    probes = []
    for identifier in manifest["probes"]:
        listing = await session.get(listings.Listing, UUID(identifier))
        deadline = (
            await session.scalars(
                select(Deadline).where(Deadline.key == f"listing:{identifier}")
            )
        ).one()
        delay = (
            (deadline.processed_at - deadline.due_at).total_seconds()
            if deadline.processed_at is not None
            else None
        )
        probes.append(
            {
                "id": identifier,
                "due_at": deadline.due_at,
                "processed_at": deadline.processed_at,
                "delay_seconds": delay,
                "status": listing.status,
            }
        )
        if (
            delay is None
            or not 0 <= delay <= DEADLINE_THRESHOLD
            or listing.status != "expired"
        ):
            errors.append(
                f"expiry probe {identifier} did not complete within 60 seconds"
            )

    return {
        "errors": errors,
        "capacity": peak.event_capacity,
        "registered": peak.event_registered,
        "interaction_rows": len(interactions),
        "queue_rows": len(queue),
        "outcomes": Counter(replies.values()),
        "deadline_probes": probes,
    }


async def run(args):
    settings = get_settings()
    if settings.environment not in ("staging", "test") or settings.database_url is None:
        raise SampleError("trial fixtures require a dedicated staging or test database")
    engine = create_engine(settings, pooled=False)
    try:
        async with create_session_factory(engine)() as session, session.begin():
            await guard_database(session, generate=False)
            if args.command == "prepare":
                result, tokens = await prepare(
                    session, settings, Load.read(args.config), args.commit
                )
            else:
                manifest = json.loads(args.manifest.read_text())
                burst = (
                    json.loads(args.burst.read_text()) if args.burst.exists() else []
                )
                result = await verify(session, settings, manifest, burst)
        if args.command == "prepare":
            with os.fdopen(
                os.open(args.tokens, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w"
            ) as output:
                json.dump(tokens, output)
        save(args.output, result)
        return bool(result.get("errors"))
    finally:
        await engine.dispose()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dedicated-database", action="store_true", required=True)
    commands = parser.add_subparsers(dest="command", required=True)
    prep = commands.add_parser("prepare")
    prep.add_argument("--config", type=Path, required=True)
    prep.add_argument("--commit", required=True)
    prep.add_argument("--tokens", type=Path, required=True)
    check = commands.add_parser("verify")
    check.add_argument("--manifest", type=Path, required=True)
    check.add_argument("--burst", type=Path, required=True)
    for command in (prep, check):
        command.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    try:
        return asyncio.run(run(args))
    except SQLAlchemyError:
        parser.exit(1, "Database operation failed. Check the stand logs privately.\n")
    except (SampleError, ValueError, OSError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    raise SystemExit(main())
