"""Check persisted dataset invariants and count the rows actually written."""

from collections.abc import Mapping
from dataclasses import asdict
from datetime import datetime
from math import isclose
from typing import Any

from sqlalchemy import select, text
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Settings
from campus.modules import identity, listings, reputation
from campus.seed.sample_accounts import EMAIL_DOMAIN
from campus.seed.sample_listings import ITEMS, LOAD_EVENT_TITLE
from campus.seed.sample_options import ACCOUNT_TYPES, SCENARIOS


class SampleError(Exception):
    """An unsafe operation or a dataset that failed verification."""


# Use the history view so duplicate sequences across partitions also fail.
CHECKS = {
    "event places": """
        WITH registrations AS (
            SELECT listing_id, count(*) AS seats FROM listing_interaction
            WHERE status IN ('accepted', 'completed', 'no_show') GROUP BY listing_id
        ), offers AS (
            SELECT listing_id, count(*) AS seats FROM listing_waitlist
            WHERE status = 'offered' AND offer_expires_at > :now GROUP BY listing_id
        )
        SELECT l.id FROM listing l
        LEFT JOIN registrations r ON r.listing_id = l.id
        LEFT JOIN offers o ON o.listing_id = l.id
        WHERE l.kind = 'event' AND (
            l.event_registered <> coalesce(r.seats, 0) OR
            l.event_registered + coalesce(o.seats, 0) > l.event_capacity
        )
    """,
    "purchase shares": """
        WITH shares AS (
            SELECT listing_id, sum(units) AS units,
                   bool_or(units IS NULL) AS missing_units
            FROM listing_interaction
            WHERE status IN ('accepted', 'completed', 'no_show') GROUP BY listing_id
        ), offers AS (
            SELECT listing_id, sum(offer_units) AS units FROM listing_waitlist
            WHERE status = 'offered' AND offer_expires_at > :now GROUP BY listing_id
        )
        SELECT l.id FROM listing l LEFT JOIN shares s ON s.listing_id = l.id
        LEFT JOIN offers o ON o.listing_id = l.id
        WHERE l.kind = 'purchase' AND (
            s.missing_units OR l.purchase_taken_units <> coalesce(s.units, 0) OR
            l.purchase_taken_units + coalesce(o.units, 0) >
                coalesce(l.purchase_fixed_units, l.purchase_max_units) OR
            l.purchase_fixed_units > l.purchase_max_units
        )
    """,
    "single executor": """
        SELECT l.id FROM listing l JOIN listing_interaction i ON i.listing_id = l.id
        WHERE l.kind = 'help' AND i.status = 'accepted'
        GROUP BY l.id HAVING count(*) > 1 OR NOT bool_and(i.executor)
    """,
    "unique, contiguous message sequences": """
        SELECT c.id FROM chat c LEFT JOIN chat_message_history m ON m.chat_id = c.id
        GROUP BY c.id HAVING c.last_sequence <> count(m.id)
            OR count(m.id) <> count(DISTINCT m.sequence)
            OR count(m.id) <> count(DISTINCT m.client_id)
            OR coalesce(max(m.sequence), 0) <> c.last_sequence
    """,
    "durable message identities": """
        SELECT coalesce(m.chat_id, d.chat_id) FROM chat_message_history m
        FULL JOIN chat_message_dedup d USING (chat_id, client_id)
        WHERE (m.id, m.sequence, m.sender_id, m.created_at) IS DISTINCT FROM
              (d.message_id, d.sequence, d.sender_id, d.message_created_at)
    """,
    "review identity and participants": """
        SELECT r.id FROM reputation_review r
        JOIN listing_interaction i ON i.id = r.interaction_id
        JOIN listing l ON l.id = r.listing_id
        WHERE r.kind <> l.kind OR l.id <> i.listing_id
          OR (l.kind <> 'event' AND i.status <> 'completed')
          OR NOT ((r.author_id = l.author_id AND r.subject_id = i.participant_id)
               OR (r.subject_id = l.author_id AND r.author_id = i.participant_id))
        UNION ALL
        SELECT (array_agg(id))[1] FROM reputation_review
        GROUP BY CASE WHEN kind = 'purchase' THEN listing_id ELSE interaction_id END,
                 author_id, CASE WHEN kind = 'purchase' THEN subject_id END
        HAVING count(*) > 1
    """,
    "cross-listing history": """
        SELECT e.id FROM listing_event e JOIN listing_interaction i
        ON i.id = e.interaction_id WHERE e.listing_id <> i.listing_id
    """,
}


async def verify_history(session: AsyncSession) -> None:
    # Window functions preserve journal ordering for each listing and each
    # interaction independently, then compare its last entry to the live row.
    query = text("""
        WITH journal AS (
            SELECT e.*, lag(status) OVER history AS prior,
                   lag(version) OVER history AS prior_version,
                   row_number() OVER history AS position
            FROM listing_event e WHERE waitlist_entry_id IS NULL
            WINDOW history AS (
                PARTITION BY listing_id, interaction_id ORDER BY created_at, id
            )
        ), aggregate_order AS (
            SELECT id, version, lag(version) OVER (
                PARTITION BY listing_id ORDER BY created_at, id
            ) AS prior_version
            FROM listing_event
        ), latest AS (
            SELECT DISTINCT ON (listing_id, interaction_id)
                listing_id, interaction_id, status, stage
            FROM journal ORDER BY listing_id, interaction_id, position DESC
        ), versions AS (
            SELECT listing_id, max(version) AS last_version
            FROM listing_event GROUP BY listing_id
        )
        SELECT l.id FROM listing l
        LEFT JOIN latest j ON j.listing_id = l.id AND j.interaction_id IS NULL
        LEFT JOIN versions v ON v.listing_id = l.id
        WHERE l.status IS DISTINCT FROM j.status OR l.version <> v.last_version
        UNION ALL
        SELECT i.id FROM listing_interaction i
        LEFT JOIN latest j ON j.interaction_id = i.id AND j.listing_id = i.listing_id
        WHERE (i.status, i.stage) IS DISTINCT FROM (j.status, j.stage)
        UNION ALL
        SELECT id FROM journal WHERE prior IS DISTINCT FROM previous_status
            OR version < prior_version
        UNION ALL
        SELECT id FROM aggregate_order WHERE version < prior_version
        LIMIT 1
    """)
    mismatch = await session.scalar(query)
    if mismatch is not None:
        raise SampleError(f"history does not match current state for {mismatch}")

    edges = await session.execute(
        text("""
        SELECT DISTINCT interaction_id IS NOT NULL, previous_status, status
        FROM listing_event WHERE waitlist_entry_id IS NULL
    """)
    )
    for interaction, before, after in edges:
        if before is None or before == after:
            continue
        if interaction:
            valid = (before, after) in listings.TRANSITIONS
        else:
            valid = (
                after in listings.LISTING_TRANSITIONS[listings.ListingStatus(before)]
            )
        if not valid:
            raise SampleError(
                f"history contains an invalid transition {before} -> {after}"
            )


async def verify_aggregates(
    session: AsyncSession, settings: Settings, now: datetime
) -> None:
    result = await session.stream_scalars(
        select(reputation.ProfileAggregate).execution_options(yield_per=500)
    )
    checked = 0
    async for row in result:
        actual = await reputation.compute_aggregates(
            session, row.user_id, settings, now
        )
        if any(
            not isclose(getattr(row, field), value)
            if isinstance(value, float)
            else getattr(row, field) != value
            for field, value in asdict(actual).items()
        ):
            raise SampleError(
                f"profile aggregate differs from its source data for {row.user_id}"
            )
        checked += 1
    missing = await session.scalar(
        text("""
        SELECT u.id FROM identity_user u LEFT JOIN reputation_profile_aggregate a
        ON u.id = a.user_id WHERE a.user_id IS NULL LIMIT 1
    """)
    )
    if missing is not None or not checked:
        raise SampleError("profile aggregates are missing")


async def group_counts(session: AsyncSession, sql: str) -> dict[str, int]:
    result = await session.execute(text(sql))
    return dict(result.all())


async def verify_sample(
    session: AsyncSession, settings: Settings, now: datetime
) -> Mapping[str, Any]:
    emails = text(
        "SELECT email FROM identity_user WHERE email NOT LIKE :pattern LIMIT 1"
    )
    if (
        await session.scalar(emails, {"pattern": f"person-%@{EMAIL_DOMAIN}"})
        is not None
    ):
        raise SampleError("database contains accounts outside the synthetic dataset")
    load = (
        await session.execute(
            select(
                listings.Listing.id,
                listings.Listing.event_capacity,
                listings.Listing.city_id,
            ).where(
                listings.Listing.kind == "event",
                listings.Listing.title == LOAD_EVENT_TITLE,
            )
        )
    ).one_or_none()
    if load is None:
        raise SampleError("the synthetic peak registration event is missing")
    for name, query in CHECKS.items():
        invalid = await session.scalar(text(query + "\nLIMIT 1"), {"now": now})
        if invalid is not None:
            raise SampleError(f"{name} invariant failed for {invalid}")
    await verify_history(session)
    await verify_aggregates(session, settings, now)
    return await report_sample(session, load.id, load.event_capacity, load.city_id)


async def report_sample(
    session: AsyncSession, load_id: object, limit: int, city_id: object
) -> Mapping[str, Any]:
    types = await group_counts(
        session, "SELECT account_type, count(*) FROM identity_user GROUP BY 1"
    )
    kinds = await group_counts(session, "SELECT kind, count(*) FROM listing GROUP BY 1")
    listing_states = await group_counts(
        session, "SELECT status, count(*) FROM listing GROUP BY 1"
    )
    interaction_states = await group_counts(
        session, "SELECT status, count(*) FROM listing_interaction GROUP BY 1"
    )
    messages = await group_counts(
        session,
        """
        SELECT 'active', count(*) FROM chat_message
        UNION ALL SELECT 'archived', count(*) FROM chat_message_archive
    """,
    )
    reviews = await group_counts(
        session,
        """
        SELECT CASE WHEN published_at IS NULL THEN 'unrevealed' ELSE 'revealed' END,
               count(*) FROM reputation_review GROUP BY 1
    """,
    )
    scenarios = {name: kinds.get(name, 0) for name in SCENARIOS[1:]}
    scenarios["items"] = sum(kinds.get(kind, 0) for kind in ITEMS)
    if (
        set(ACCOUNT_TYPES) - types.keys()
        or set(listings.ListingStatus) - listing_states.keys()
        or set(listings.InteractionStatus) - interaction_states.keys()
        or any(not kinds.get(kind) for kind in (*ITEMS, *SCENARIOS[1:]))
        or not all(messages.values())
        or {"revealed", "unrevealed"} - reviews.keys()
    ):
        raise SampleError(
            "required accounts, scenarios, statuses, messages or reviews are missing"
        )
    percentages = {}
    for key, distribution in (
        ("accounts_by_type", types),
        ("listings_by_scenario", scenarios),
        ("messages", messages),
        ("reviews", reviews),
    ):
        total = sum(distribution.values())
        percentages[key] = {
            name: round(count * 100 / total, 2) for name, count in distribution.items()
        }
    return {
        "percentages": percentages,
        "accounts": sum(types.values()),
        "accounts_by_type": types,
        "accounts_by_city": await group_counts(
            session,
            """
            SELECT c.code, count(*) FROM identity_user u
            JOIN university_city c ON c.id = u.city_id GROUP BY 1
        """,
        ),
        "roles": await group_counts(
            session, "SELECT role, count(*) FROM identity_role_assignment GROUP BY 1"
        ),
        "affiliations": await group_counts(
            session,
            """
            SELECT concat(kind, ':', state), count(*)
            FROM identity_affiliation GROUP BY 1
        """,
        ),
        "listings_by_scenario": scenarios,
        "listings_by_kind": kinds,
        "listing_statuses": listing_states,
        "interaction_statuses": interaction_states,
        "reviews": reviews,
        "messages": messages,
        "chats": await group_counts(
            session, "SELECT kind, count(*) FROM chat GROUP BY 1"
        ),
        "history_entries": await session.scalar(
            text("SELECT count(*) FROM listing_event")
        ),
        "profile_aggregates": await session.scalar(
            text("SELECT count(*) FROM reputation_profile_aggregate")
        ),
        "database_bytes": await session.scalar(
            text("SELECT pg_database_size(current_database())")
        ),
        "load_event": {
            "id": str(load_id),
            "capacity": limit,
            "city": await session.scalar(
                text("SELECT code FROM university_city WHERE id = :id"), {"id": city_id}
            ),
            "student_accounts_in_city": await session.scalar(
                select(text("count(*)"))
                .select_from(identity.User)
                .where(
                    identity.User.city_id == city_id,
                    identity.User.account_type == "student",
                )
            ),
        },
    }
