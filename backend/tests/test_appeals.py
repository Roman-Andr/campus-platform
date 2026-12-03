"""Appeal access, race and SLA contracts on PostgreSQL."""

import asyncio
from datetime import timedelta
from uuid import UUID, uuid4

import pytest
import time_machine
from sqlalchemy import select

from campus.core import clock
from campus.core.audit import AuditRecord
from campus.core.outbox import OutboxMessage
from campus.modules.identity import Role
from campus.modules.listings import Interaction, InteractionStatus, Listing
from campus.modules.moderation import ComplaintCase, DisputeAction, DisputeKind
from campus.modules.realtime import centrifugo
from campus.modules.reputation import NoShowMark, NoShowStatus
from tests.affiliation_helpers import confirm_areas
from tests.test_complaints import case_of, complain, configure, reason
from tests.test_complaints import decide as decide_complaint
from tests.test_disputes import (
    administrator,
    auth,
    borrower,
    db_row,
    grant,
    instant,
    long_lived_access,
    moderator,
    new_student,
    open_case,
    owner,
    parse_instant,
    places,
)
from tests.test_disputes import decide as decide_dispute
from tests.test_listing_purchase import deadlines, join, open_payment, publish_purchase
from tests.test_listings import publish
from tests.test_moderation_admin import assert_problem, call, sign_in
from tests.test_no_show import mark, scheduled
from tests.test_profile import Account, Places
from tests.test_realtime import FakeCentrifugo
from tests.test_sanctions import HIDE, block_account

__all__ = [
    "administrator",
    "auth",
    "borrower",
    "long_lived_access",
    "moderator",
    "owner",
    "places",
    "reason",
]

APPEALS = "/appeals"
SOURCES = APPEALS + "/decisions"
BODY = {"outcome": "dismissed", "reason": "Reviewed the original decision"}
ADMIN_DISPUTES = "/admin/disputes"


async def test_blocked_owner_and_two_postgres_races(  # noqa: PLR0913, PLR0915
    owner: Account,
    borrower: Account,
    administrator: Account,
    moderator: Account,
    *,
    places: Places,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    auth = owner.auth
    realtime = FakeCentrifugo()
    monkeypatch.setattr(centrifugo, "centrifugo_client", lambda _: realtime)
    headman = await sign_in(
        auth, "appeal-headman@staff.example", role=Role.HEADMAN, places=places
    )
    another = await sign_in(auth, "appeal-other@staff.example", role=Role.MODERATOR)
    block = await block_account(
        administrator, owner, ends_at=(clock.now() + timedelta(days=2)).isoformat()
    )
    original = block["decision_id"]
    restricted = Account(auth, await auth.login())
    source = await call(restricted, "GET", f"{SOURCES}/{original}")
    assert source.status_code == 200, source.text
    assert source.json()["target"] == "account_block"
    assert source.json()["has_appeal"] is False
    assert source.json()["my_appeal_id"] is None
    assert parse_instant(source.json()["block_ends_at"]) == parse_instant(
        block["ends_at"]
    )
    assert (await call(restricted, "GET", SOURCES)).json()["items"] == [source.json()]
    denied = await call(borrower, "GET", f"{SOURCES}/{original}")
    assert_problem(denied, 404, "not_found")
    payload = {"decision_id": original, "reason": "My appeal"}
    assert_problem(await call(borrower, "POST", APPEALS, payload), 404, "not_found")

    keys = [str(uuid4()), str(uuid4())]
    filed = await asyncio.gather(
        *(call(restricted, "POST", APPEALS, payload, key=key) for key in keys)
    )
    assert sorted(result.status_code for result in filed) == [201, 409]
    winner_index = next(
        i for i, result in enumerate(filed) if result.status_code == 201
    )
    appeal = filed[winner_index].json()
    [tracked] = (await call(restricted, "GET", SOURCES)).json()["items"]
    assert tracked["has_appeal"] is True
    assert tracked["my_appeal_id"] == appeal["id"]
    read = f"{APPEALS}/{appeal['id']}"
    assert_problem(await call(borrower, "GET", read), 404, "not_found")
    replay = await call(restricted, "POST", APPEALS, payload, key=keys[winner_index])
    assert replay.json() == appeal
    assert replay.headers["Idempotent-Replayed"] == "true"
    changed = await call(
        restricted,
        "POST",
        APPEALS,
        {**payload, "reason": "Different"},
        key=keys[winner_index],
    )
    assert_problem(changed, 422, "idempotency_key_reused")
    path = f"/admin{read}/decision"
    for unauthorized in (administrator, borrower, headman):
        assert_problem(await call(unauthorized, "POST", path, BODY), 403, "forbidden")

    review_keys = [str(uuid4()), str(uuid4())]
    reviewers = [moderator, another]
    decisions = await asyncio.gather(
        *(
            call(reviewer, "POST", path, BODY, key=key)
            for reviewer, key in zip(reviewers, review_keys, strict=True)
        )
    )
    assert sorted(result.status_code for result in decisions) == [200, 409]
    winner_index = next(
        i for i, result in enumerate(decisions) if result.status_code == 200
    )
    final = decisions[winner_index].json()
    replay = await call(
        reviewers[winner_index], "POST", path, BODY, key=review_keys[winner_index]
    )
    assert replay.json() == final
    assert replay.headers["Idempotent-Replayed"] == "true"
    assert (await call(restricted, "GET", read)).json() == final
    assert_problem(
        await call(
            reviewers[winner_index],
            "POST",
            path,
            {**BODY, "reason": "Changed"},
            key=review_keys[winner_index],
        ),
        422,
        "idempotency_key_reused",
    )
    await auth.db.rollback()
    records = list(
        await auth.db.scalars(
            select(AuditRecord).where(
                AuditRecord.action == "moderation.appeal.decide",
                AuditRecord.object_id == UUID(appeal["id"]),
            )
        )
    )
    assert len(records) == 1
    assert records[0].reason == BODY["reason"]
    notifications = await auth.db.scalars(
        select(OutboxMessage).where(
            OutboxMessage.topic == "notifications.send",
            OutboxMessage.payload["params"]["appeal_id"].as_string() == appeal["id"],
        )
    )
    [notification] = notifications.all()
    assert notification.payload["params"]["outcome"] == final["outcome"]
    assert final["decision_reason"] == BODY["reason"]
    final_decision_id = str(records[0].id)
    await auth.db.rollback()
    assert_problem(
        await call(
            restricted, "POST", APPEALS, {**payload, "decision_id": final_decision_id}
        ),
        404,
        "not_found",
    )


async def test_appellant_cannot_review_even_as_administrator(
    owner: Account, moderator: Account
) -> None:
    listing = await publish(owner)
    hidden = await call(
        moderator, "POST", f"{HIDE}{listing['id']}/hide", {"reason": "Rule"}
    )
    assert hidden.status_code == 201, hidden.text
    filed = await call(
        owner,
        "POST",
        APPEALS,
        {"decision_id": hidden.json()["decision_id"], "reason": "Please reassess"},
    )
    assert filed.status_code == 201, filed.text
    await grant(owner, Role.ADMINISTRATOR)
    assert_problem(
        await call(
            owner, "POST", f"/admin/appeals/{filed.json()['id']}/decision", BODY
        ),
        403,
        "forbidden",
    )


async def test_complaint_and_auto_hide_targets_survive_reopen(  # noqa: PLR0915 - timing across both case lifecycles
    owner: Account, borrower: Account, moderator: Account, reason: str, places: Places
) -> None:
    auth = owner.auth
    configure(auth, complaint_target_time=timedelta(hours=70))
    reporter = await new_student(auth, places, 61)
    start = clock.now()
    with time_machine.travel(start, tick=False):
        listing = await publish(owner, audience="community")
        first = await complain(borrower, "listing", listing["id"], reason)
        assert first.status_code == 201, first.text
        case_id = first.json()["case_id"]
        row = await case_of(moderator, case_id)
        assert parse_instant(row["deadline_at"]) == start + timedelta(hours=70)
        assert not row["overdue"]
        assert row["reaction_time_seconds"] is None
    with time_machine.travel(start + timedelta(hours=71), tick=False):
        assert (await case_of(moderator, case_id))["overdue"]
        regular = await decide_complaint(moderator, case_id, "dismiss", row["version"])
        assert regular.status_code == 200, regular.text
        assert regular.json()["reaction_time_seconds"] == 71 * 3600

    configure(
        auth,
        complaint_hide_threshold=1,
        auto_hide_target_time=timedelta(hours=23),
    )
    with time_machine.travel(start + timedelta(days=3), tick=False):
        another = await publish(owner, audience="community")
        automatic = await complain(reporter, "listing", another["id"], reason)
        assert automatic.status_code == 201, automatic.text
        case_id = automatic.json()["case_id"]
        row = await case_of(moderator, case_id)
        hidden_at = parse_instant(row["auto_hidden_at"])
        deadline = hidden_at + timedelta(hours=23)
        assert parse_instant(row["deadline_at"]) == deadline
        sources = await call(owner, "GET", SOURCES)
        source = next(
            s for s in sources.json()["items"] if s["object_id"] == another["id"]
        )
        original = source["decision_id"]
        assert source["target"] == "content_hide"
        assert source["reason_codes"]
        assert (await call(reporter, "GET", SOURCES)).json()["items"] == []
        filed = await call(
            owner, "POST", APPEALS, {"decision_id": original, "reason": "Mistake"}
        )
        assert filed.status_code == 201, filed.text
        appeal_id = filed.json()["id"]
        appeal_deadline = hidden_at + timedelta(hours=72)
        assert parse_instant(filed.json()["deadline_at"]) == appeal_deadline
    with time_machine.travel(deadline, tick=False):
        assert (await case_of(moderator, case_id))["overdue"] is False
    with time_machine.travel(deadline + timedelta(seconds=1), tick=False):
        assert (await case_of(moderator, case_id))["overdue"] is True
        final = await call(
            moderator,
            "POST",
            f"/admin/appeals/{appeal_id}/decision",
            {**BODY, "outcome": "upheld"},
        )
        assert final.status_code == 200, final.text
        assert final.json()["reaction_time_seconds"] == 23 * 3600 + 1
        row = await case_of(moderator, case_id)
        assert row["hidden_at"] is None
        assert parse_instant(row["deadline_at"]) == deadline
        assert row["overdue"]
        case = await db_row(owner, ComplaintCase, UUID(case_id))
        assert case.auto_hidden_at == hidden_at
        listing_row = await db_row(owner, Listing, UUID(another["id"]))
        assert listing_row.status != "hidden"


async def test_dispute_appeal_removes_penalty_with_one_final_decision(
    owner: Account, borrower: Account, moderator: Account, administrator: Account
) -> None:
    start = clock.now()
    with time_machine.travel(start, tick=False):
        listing, interaction = await scheduled(
            owner, borrower, start + timedelta(hours=2)
        )
    opened_at = start + timedelta(days=2)
    with time_machine.travel(opened_at, tick=False):
        assert (await mark(owner, listing, interaction, "Missing")).status_code == 200
        made = await open_case(borrower, DisputeKind.NO_SHOW, listing, interaction)
        assert made.status_code == 201, made.text
        dispute_id = made.json()["id"]
        path = f"{ADMIN_DISPUTES}/{dispute_id}"
    with time_machine.travel(opened_at + timedelta(hours=24), tick=False):
        detail = (await call(moderator, "GET", path)).json()
        assert not detail["overdue"]
        assert detail["reaction_time_seconds"] is None
    decided_at = opened_at + timedelta(hours=26)
    with time_machine.travel(decided_at, tick=False):
        assert (await call(moderator, "GET", path)).json()["overdue"] is True
        decided = await decide_dispute(moderator, dispute_id, DisputeAction.KEEP)
        assert decided.status_code == 200, decided.text
        assert decided.json()["reaction_time_seconds"] == 26 * 3600
        original = (await call(borrower, "GET", SOURCES)).json()["items"][0]
        assert original["object_id"] == dispute_id
        assert original["target"] == "dispute_resolution"
        assert original["dispute_action"] == "keep"
        filed = await call(
            borrower,
            "POST",
            APPEALS,
            {"decision_id": original["decision_id"], "reason": "The mark is wrong."},
        )
        assert filed.status_code == 201, filed.text
        second = await call(
            owner,
            "POST",
            APPEALS,
            {"decision_id": original["decision_id"], "reason": "Same decision."},
        )
        assert_problem(second, 409, "appeal_exists")
        other_party_source = (
            await call(owner, "GET", f"{SOURCES}/{original['decision_id']}")
        ).json()
        assert other_party_source["has_appeal"] is True
        assert other_party_source["my_appeal_id"] is None
        appeal_path = f"/admin/appeals/{filed.json()['id']}"
    with time_machine.travel(decided_at + timedelta(hours=72), tick=False):
        assert not (await call(administrator, "GET", appeal_path)).json()["overdue"]
    with time_machine.travel(decided_at + timedelta(hours=73), tick=False):
        assert (await call(administrator, "GET", appeal_path)).json()["overdue"]
        action = {**BODY, "outcome": "upheld", "dispute_action": "lift_no_show"}
        assert_problem(
            await call(moderator, "POST", f"{appeal_path}/decision", action),
            403,
            "forbidden",
        )
        invalid = await call(
            administrator,
            "POST",
            f"{appeal_path}/decision",
            {**action, "dispute_action": "keep"},
        )
        assert_problem(invalid, 422, "dispute_action_invalid")
        result = await call(administrator, "POST", f"{appeal_path}/decision", action)
        assert result.status_code == 200, result.text
        assert result.json()["reaction_time_seconds"] == 73 * 3600
        assert result.json()["dispute_action"] == "lift_no_show"
        assert (await call(administrator, "GET", path)).json()[
            "reaction_time_seconds"
        ] == 26 * 3600
    row = await db_row(owner, Interaction, UUID(interaction["id"]))
    assert row.status == InteractionStatus.NO_SHOW
    marks = list(
        await owner.auth.db.scalars(
            select(NoShowMark).where(NoShowMark.interaction_id == row.id)
        )
    )
    assert len(marks) == 1
    assert marks[0].status == NoShowStatus.REMOVED


async def test_scoped_hide_and_upheld_complaint_sources_are_author_only(
    owner: Account,
    moderator: Account,
    administrator: Account,
    places: Places,
    reason: str,
) -> None:
    headman = await new_student(owner.auth, places, 62)
    await confirm_areas(headman)
    await confirm_areas(owner)
    await grant(headman, Role.HEADMAN, places)
    listing = await publish(owner, visibility="dormitory")
    complaint = await complain(headman, "listing", listing["id"], reason)
    assert complaint.status_code == 201, complaint.text
    case_id = complaint.json()["case_id"]
    case = await case_of(moderator, case_id)
    assert case["auto_hidden_at"] is None
    assert parse_instant(case["deadline_at"]) == (
        parse_instant(case["opened_at"]) + timedelta(hours=72)
    )
    [hidden] = (await call(owner, "GET", SOURCES)).json()["items"]
    assert hidden["object_id"] == listing["id"]
    decision = await decide_complaint(moderator, case_id, "uphold", case["version"])
    assert decision.status_code == 200, decision.text
    sources = (await call(owner, "GET", SOURCES)).json()["items"]
    original = next(
        item for item in sources if item["decision_id"] != hidden["decision_id"]
    )
    assert original["object_id"] == listing["id"]
    assert original["complaint_case_id"] == case_id
    for item in (hidden, original):
        assert_problem(
            await call(headman, "GET", f"{SOURCES}/{item['decision_id']}"),
            404,
            "not_found",
        )
    filed = await call(
        owner,
        "POST",
        APPEALS,
        {"decision_id": original["decision_id"], "reason": "Please restore my listing"},
    )
    assert filed.status_code == 201, filed.text
    path = f"/admin/appeals/{filed.json()['id']}"
    upheld = {**BODY, "outcome": "upheld"}
    assert_problem(
        await call(moderator, "POST", f"{path}/decision", upheld), 403, "forbidden"
    )
    final = await call(administrator, "POST", f"{path}/decision", upheld)
    assert final.status_code == 200, final.text
    panel = (await call(administrator, "GET", path)).json()
    assert panel["reviewer_id"] == administrator.tokens["user"]["id"]
    assert (
        await call(owner, "GET", f"{SOURCES}/{original['decision_id']}")
    ).json() == {**original, "has_appeal": True, "my_appeal_id": filed.json()["id"]}
    assert (await db_row(owner, Listing, UUID(listing["id"]))).status != "hidden"
    assert (await case_of(moderator, case_id))["status"] == "upheld"


@pytest.mark.parametrize(
    ("original_action", "correction", "newer_claim", "stage"),
    [
        (DisputeAction.CONFIRM_PAYMENT, DisputeAction.REJECT_PAYMENT, False, "fixed"),
        (DisputeAction.REJECT_PAYMENT, DisputeAction.CONFIRM_PAYMENT, False, "paid"),
        (DisputeAction.REJECT_PAYMENT, DisputeAction.CONFIRM_PAYMENT, True, "fixed"),
    ],
)
async def test_dispute_appeal_corrects_only_the_current_payment_mark(  # noqa: PLR0913
    owner: Account,
    borrower: Account,
    moderator: Account,
    administrator: Account,
    *,
    original_action: DisputeAction,
    correction: DisputeAction,
    newer_claim: bool,
    stage: str,
) -> None:
    deadline = clock.now() + timedelta(hours=2)
    listing = await publish_purchase(
        owner, min_units=1, max_units=10, collection_deadline=instant(deadline)
    )
    assert (await join(borrower, listing, 2)).status_code == 201
    payment = f"/listings/{listing['id']}/shares/me/payment"
    with time_machine.travel(deadline + timedelta(seconds=1), tick=False):
        assert await deadlines(owner) == 1
        result = await open_payment(owner, listing, deadline + timedelta(days=3))
        assert result.status_code == 200, result.text
        claimed = await call(borrower, "POST", f"{payment}/claims")
        assert claimed.status_code == 201, claimed.text
    claim = claimed.json()
    decided_at = parse_instant(claim["dispute_available_at"])
    with time_machine.travel(decided_at, tick=False):
        opened = await open_case(
            borrower, DisputeKind.PAYMENT, listing, {"id": claim["interaction_id"]}
        )
        assert opened.status_code == 201, opened.text
        decided = await decide_dispute(moderator, opened.json()["id"], original_action)
        assert decided.status_code == 200, decided.text
        [source] = (await call(borrower, "GET", SOURCES)).json()["items"]
        filed = await call(
            borrower,
            "POST",
            APPEALS,
            {"decision_id": source["decision_id"], "reason": "Check the payment again"},
        )
        assert filed.status_code == 201, filed.text
    with time_machine.travel(decided_at + timedelta(hours=1), tick=False):
        if newer_claim:
            renewed = await call(borrower, "POST", f"{payment}/claims")
            assert renewed.status_code == 201, renewed.text
        appeal_id = filed.json()["id"]
        final = await call(
            administrator,
            "POST",
            f"/admin/appeals/{appeal_id}/decision",
            {**BODY, "outcome": "upheld", "dispute_action": correction},
        )
        if newer_claim:
            assert_problem(final, 409, "purchase_payment_unavailable")
            assert (await call(borrower, "GET", f"{APPEALS}/{appeal_id}")).json()[
                "outcome"
            ] is None
            status = "claimed"
        else:
            assert final.status_code == 200, final.text
            status = "confirmed" if stage == "paid" else "rejected"
        state = await call(borrower, "GET", payment)
        assert state.json()["status"] == status
    assert (
        await db_row(owner, Interaction, UUID(claim["interaction_id"]))
    ).stage == stage
