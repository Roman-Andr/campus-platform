"""Each specification cell is an HTTP probe or an explicit feature skip."""

from uuid import UUID, uuid4

import httpx2
import pytest
from sqlalchemy import select, update

from campus.core.audit import record_action
from campus.modules.identity import (
    BLOCK_ACTION,
    DocumentKind,
    DocumentVersion,
    Role,
    RoleAssignment,
    User,
)
from campus.modules.moderation import ComplaintCase, ComplaintReason
from tests.affiliation_helpers import confirm_areas
from tests.panel import open_panel
from tests.role_action_matrix import (
    ALIASES,
    COLUMNS,
    KNOWN_FAILURES,
    LIVE,
    MATRIX,
    PENDING,
    USER_ACTIONS,
    Case,
    Grant,
    cases,
)
from tests.test_chat import create_chat, send_message
from tests.test_confirmation_code import confirm, issue
from tests.test_identity import Auth
from tests.test_listings import move, owner, publish, request, reserve
from tests.test_moderation_admin import call
from tests.test_profile import Account, Places, auth, moscow_profile, places

__all__ = ["auth", "owner", "places"]


def test_matrix_is_complete() -> None:
    # Independent inventory: dropping a row/column must fail, not silently
    # reduce the generated test suite. Expectations live only in test data.
    assert set(MATRIX) == {
        "publish_respond",
        "finish_review",
        "complain_dispute_appeal",
        "student_feed",
        "message",
        "create_club",
        "forum_comment_react",
        "vote",
        "book",
        "ai",
        "follow_personal_page",
        "pin",
        "hide",
        "manage_resources",
        "moderate",
        "review_appeal",
        "administrate",
        "audit_dashboard_export",
    }
    assert COLUMNS == (
        "student",
        "employee",
        "alumni",
        "headman",
        "moderator",
        "administrator",
    )
    assert len(MATRIX) == 18
    assert all(len(row) == 6 for row in MATRIX.values())
    assert all(isinstance(grant, Grant) for row in MATRIX.values() for grant in row)
    assert set(LIVE) | set(PENDING) == set(MATRIX)
    inventory = cases()
    for action in MATRIX:
        for column in COLUMNS:
            cell = [c for c in inventory if c.action == action and c.actor == column]
            assert cell
            assert all(c.probe in LIVE.get(action, ()) or c.issue for c in cell)
    assert len({c.id for c in inventory}) == len(inventory)
    assert set(KNOWN_FAILURES) <= {c.id for c in inventory}
    assert all(c.issue is None or c.issue > 0 for c in inventory)
    for action in USER_ACTIONS:
        for actor, column in ALIASES.items():
            assert any(
                c.action == action and c.actor == actor and c.column == column
                for c in inventory
            )


@pytest.fixture
async def actor(case: Case, auth: Auth, places: Places) -> Account:
    staff = case.actor in {
        "employee",
        "employee_moderator",
        "employee_administrator",
        "former_employee",
    }
    email = "matrix@staff.example" if staff else "matrix@university.example"
    account = Account(auth, await auth.login(email=email))
    assert (
        await account.put(moscow_profile(places, course=None if staff else 2))
    ).status_code == 200
    user_id = UUID(account.tokens["user"]["id"])
    if case.actor in {"alumni", "former_employee"}:
        # Simulate the future #73 transition after a complete profile.
        # Preserve the employee profile without a student course.
        await auth.db.execute(
            update(User)
            .where(User.id == user_id)
            .values(account_type="former_employee" if staff else "alumni")
        )
    role = {
        "headman": Role.HEADMAN,
        "moderator": Role.MODERATOR,
        "administrator": Role.ADMINISTRATOR,
        "employee_moderator": Role.MODERATOR,
        "employee_administrator": Role.ADMINISTRATOR,
    }.get(case.actor)
    if role:
        auth.db.add(
            RoleAssignment(
                user_id=user_id,
                role=role,
                dormitory_id=places.dubki if role == Role.HEADMAN else None,
            )
        )
    await auth.db.commit()
    if case.probe == "publish_dormitory" and not staff and case.actor != "alumni":
        await confirm_areas(account)
    if (
        case.action == "student_feed"
        and case.actor in {"student", "headman", "moderator"}
        and any(scope in case.probe for scope in ("dormitory", "faculty"))
    ):
        await confirm_areas(account)
    await open_panel(auth.db, account.tokens)
    return account


def assert_status(response: httpx2.Response, expected: int) -> None:
    assert response.status_code == expected, response.text
    if expected in {403, 404}:
        assert response.headers["content-type"] == "application/problem+json"


async def publish_respond(case: Case, actor: Account, owner: Account) -> None:
    audience = "students" if case.probe.endswith("students") else "community"
    allowed = case.grant != Grant.NO and not (
        case.grant == Grant.COMMUNITY
        and (audience == "students" or case.probe == "publish_dormitory")
    )
    if case.probe.startswith("publish"):
        category = (await request(actor, "GET", "/categories")).json()["items"][0]["id"]
        response = await request(
            actor,
            "POST",
            "/giveaways",
            {
                "title": "Matrix desk",
                "description": "Collect on campus",
                "category_id": category,
                "audience": audience,
                "visibility": "dormitory"
                if case.probe == "publish_dormitory"
                else "city",
            },
        )
    else:
        listing = await publish(owner, audience=audience)
        response = await reserve(actor, listing)
    assert_status(response, 201 if allowed else 403)


async def student_feed(case: Case, actor: Account, owner: Account) -> None:
    scope = next(
        (kind for kind in ("dormitory", "faculty") if kind in case.probe), "city"
    )
    if scope != "city":
        await confirm_areas(owner)
    audience = "community" if case.probe.endswith("community") else "students"
    listing = await publish(owner, audience=audience, visibility=scope)
    assert listing["audience"] == audience
    assert listing["visibility"] == scope
    allowed = case.grant in {Grant.YES, Grant.COMPLAINT} or (
        scope != "city" and case.actor == "employee_administrator"
    )
    if case.probe.startswith("feed"):
        control = await publish(owner, audience="community")
        response = await request(actor, "GET", f"?area={scope}")
        assert_status(response, 200)
        ids = {item["id"] for item in response.json()["items"]}
        assert (listing["id"] in ids) == allowed
        if scope == "city":
            assert control["id"] in ids
    else:
        response = await request(actor, "GET", f"/{listing['id']}")
        # Hidden resources use 404, and feeds omit them instead of 403.
        assert_status(response, 200 if allowed else 404)


async def continue_interaction(case: Case, actor: Account, owner: Account) -> None:
    # Start while eligible, then restore the matrix type using the same token.
    db = actor.auth.db
    user_id = UUID(actor.tokens["user"]["id"])
    account_type = await db.scalar(select(User.account_type).where(User.id == user_id))
    course = await db.scalar(select(User.course).where(User.id == user_id))
    await db.execute(
        update(User).where(User.id == user_id).values(account_type="student", course=2)
    )
    await db.commit()
    listing = await publish(owner, audience="community")
    response = await reserve(actor, listing)
    assert_status(response, 201)
    interaction = response.json()
    assert_status(await move(owner, listing, interaction, "accepted"), 200)
    await db.execute(
        update(User)
        .where(User.id == user_id)
        .values(account_type=account_type, course=course)
    )
    await db.commit()
    assert case.grant == Grant.YES
    response = await move(actor, listing, interaction, "cancelled")
    assert_status(response, 200)
    assert response.json()["status"] == "cancelled"


async def review_interaction(case: Case, actor: Account, owner: Account) -> None:
    """Complete a started interaction and review the other side (#63).

    The account type is restored before the review: an alumnus finishes a
    started interaction and reviews it, while publishing and responding are
    already closed for them.
    """
    db = actor.auth.db
    user_id = UUID(actor.tokens["user"]["id"])
    account_type = await db.scalar(select(User.account_type).where(User.id == user_id))
    course = await db.scalar(select(User.course).where(User.id == user_id))
    await db.execute(
        update(User).where(User.id == user_id).values(account_type="student", course=2)
    )
    await db.commit()
    listing = await publish(owner, audience="community")
    response = await reserve(actor, listing)
    assert_status(response, 201)
    interaction = response.json()
    assert_status(await move(owner, listing, interaction, "accepted"), 200)
    code = (await issue(owner, listing, interaction)).json()["code"]
    assert_status(await confirm(actor, listing, interaction, code), 200)
    await db.execute(
        update(User)
        .where(User.id == user_id)
        .values(account_type=account_type, course=course)
    )
    await db.commit()
    assert case.grant == Grant.YES
    response = await request(
        actor,
        "POST",
        f"/{listing['id']}/interactions/{interaction['id']}/review",
        {"rating": 5},
    )
    assert_status(response, 201)
    assert response.json()["mine"]["rating"] == 5


async def finish_review(case: Case, actor: Account, owner: Account) -> None:
    """The continue and review probes of the finished interaction row."""
    if case.probe == "continue":
        await continue_interaction(case, actor, owner)
    else:
        await review_interaction(case, actor, owner)


async def messaging(case: Case, actor: Account, owner: Account) -> None:
    """Chat permissions: everybody writes in an existing dialog; alumni only."""
    chats = "/api/v1/chats"

    async def create(account: Account) -> httpx2.Response:
        return await account.auth.client.post(
            chats,
            json={"recipient_id": actor.tokens["user"]["id"]}
            if account is owner
            else {"recipient_id": owner.tokens["user"]["id"]},
            headers={"Idempotency-Key": str(uuid4()), **account.headers},
        )

    if case.probe == "new_chat":
        response = await create(actor)
        assert_status(response, 201 if case.grant != Grant.EXISTING_CHAT else 403)
        if response.status_code == 201:
            assert response.json()["kind"] == "personal"
        return

    # The dialog exists already: the owner creates it, the actor writes.
    created = await create(owner)
    assert_status(created, 201)
    chat_id = created.json()["id"]
    if case.probe == "typing":
        typing = await actor.auth.client.post(
            f"{chats}/{chat_id}/presence",
            json={"typing": True, "open": True},
            headers={"Idempotency-Key": str(uuid4()), **actor.headers},
        )
        assert_status(typing, 200)
        return
    response = await actor.auth.client.post(
        f"{chats}/{chat_id}/messages",
        json={"client_id": str(uuid4()), "text": "matrix message"},
        headers={"Idempotency-Key": str(uuid4()), **actor.headers},
    )
    assert_status(response, 201)
    if case.probe == "read_receipt":
        marked = await actor.auth.client.post(
            f"{chats}/{chat_id}/read",
            json={"through_id": response.json()["id"]},
            headers={"Idempotency-Key": str(uuid4()), **actor.headers},
        )
        assert_status(marked, 200)


async def complaint_reason(actor: Account) -> str:
    """A reason of the catalogue bound to the current community rules."""
    db = actor.auth.db
    rules = await db.scalar(
        select(DocumentVersion.id)
        .where(DocumentVersion.kind == DocumentKind.RULES)
        .order_by(DocumentVersion.version.desc())
        .limit(1)
    )
    assert rules is not None
    reason = ComplaintReason(
        code="matrix",
        name_ru="Матрица",
        name_en="Matrix",
        rules_document_id=rules,
        rules_clause="1",
    )
    db.add(reason)
    await db.commit()
    return str(reason.id)


async def file_complaint(
    account: Account, target_type: str, target_id: str, reason_id: str
) -> httpx2.Response:
    return await account.auth.client.post(
        "/api/v1/complaints",
        json={
            "target_type": target_type,
            "target_id": target_id,
            "reason_id": reason_id,
        },
        headers={"Idempotency-Key": str(uuid4()), **account.headers},
    )


async def complain(case: Case, actor: Account, owner: Account) -> None:
    """Every column files a complaint about content it can read (#91)."""
    assert case.probe == "complain"
    reason_id = await complaint_reason(actor)
    listing = await publish(owner, audience="community")
    response = await file_complaint(actor, "listing", listing["id"], reason_id)
    assert_status(response, 201 if case.grant == Grant.YES else 403)


async def read_attached_chat(case: Case, actor: Account, owner: Account) -> None:
    created = await create_chat(owner, actor)
    assert_status(created, 201)
    chat_id = created.json()["id"]
    sent = await send_message(actor, chat_id, "Only in the complaint")
    assert_status(sent, 201)
    filed = await file_complaint(
        owner, "message", sent.json()["id"], await complaint_reason(owner)
    )
    assert_status(filed, 201)
    complaint = filed.json()
    path = f"/api/v1/admin/complaint-cases/{complaint['case_id']}"
    path += f"/complaints/{complaint['id']}/messages"
    response = await actor.auth.client.get(path, headers=actor.headers)
    allowed = case.grant in {Grant.YES, Grant.COMPLAINT}
    assert_status(response, 200 if allowed else 403)
    if allowed:
        assert [item["text"] for item in response.json()["items"]] == [
            "Only in the complaint"
        ]


async def file_appeal(appellant: Account, original_actor: Account) -> httpx2.Response:
    db = appellant.auth.db
    original = await record_action(
        db,
        actor_id=UUID(original_actor.tokens["user"]["id"]),
        action=BLOCK_ACTION,
        object_type="account_block",
        object_id=uuid4(),
        participant_ids=[UUID(appellant.tokens["user"]["id"])],
        reason="Matrix",
    )
    decision_id = str(original.id)
    await db.commit()
    return await call(
        appellant, "POST", "/appeals", {"decision_id": decision_id, "reason": "Matrix"}
    )


async def appeal(case: Case, actor: Account, owner: Account) -> None:
    response = await file_appeal(actor, owner)
    assert_status(response, 201 if case.grant == Grant.YES else 403)


async def review_appeal(case: Case, actor: Account, owner: Account) -> None:
    own_decision = case.probe == "own_decision"
    if own_decision:
        original_actor = actor
    else:
        original_actor = Account(
            actor.auth, await actor.auth.login(email="review-source@university.example")
        )
    filed = await file_appeal(owner, original_actor)
    assert_status(filed, 201)
    response = await call(
        actor,
        "POST",
        f"/admin/appeals/{filed.json()['id']}/decision",
        {"outcome": "dismissed", "reason": "Matrix"},
    )
    allowed = case.grant in (Grant.YES, Grant.OTHER_DECISION) and not own_decision
    assert_status(response, 200 if allowed else 403)


async def hide_content(case: Case, actor: Account, owner: Account) -> None:
    """Headmen hide only in their scope; panel roles can hide in either scope."""
    own_scope = case.probe == "own_scope"
    if own_scope:
        await confirm_areas(owner)
    listing = await publish(owner, visibility="dormitory" if own_scope else "city")
    headman = case.actor == "headman"
    base = "/moderation" if headman else "/admin/sanctions"
    response = await actor.auth.client.post(
        f"/api/v1{base}/content/listing/{listing['id']}/hide",
        json={"reason": "Matrix"},
        headers={"Idempotency-Key": str(uuid4()), **actor.headers},
    )
    allowed = case.grant == Grant.YES or (case.grant == Grant.SCOPE and own_scope)
    assert_status(response, 201 if allowed else 403)


async def block_account(case: Case, actor: Account, owner: Account) -> None:
    response = await actor.auth.client.post(
        f"/api/v1/admin/sanctions/accounts/{owner.tokens['user']['id']}",
        json={"reason": "Matrix"},
        headers={"Idempotency-Key": str(uuid4()), **actor.headers},
    )
    assert_status(response, 201 if case.grant == Grant.YES else 403)


async def moderate_complaint(case: Case, actor: Account, owner: Account) -> None:
    """Only moderators and administrators decide a complaint case (#91)."""
    assert case.probe == "complaint"
    reason_id = await complaint_reason(actor)
    filed = await file_complaint(
        owner, "profile", actor.tokens["user"]["id"], reason_id
    )
    assert_status(filed, 201)
    db = actor.auth.db
    await db.rollback()
    version = await db.scalar(
        select(ComplaintCase.version).where(
            ComplaintCase.id == UUID(filed.json()["case_id"])
        )
    )
    response = await actor.auth.client.post(
        f"/api/v1/admin/complaint-cases/{filed.json()['case_id']}/decision",
        json={"version": version, "decision": "dismiss", "reason": "Matrix"},
        headers={"Idempotency-Key": str(uuid4()), **actor.headers},
    )
    assert_status(response, 200 if case.grant == Grant.YES else 403)


async def administrate(case: Case, actor: Account, owner: Account) -> None:
    data: dict[str, str | bool]
    match case.probe:
        case "reference_data":
            path = "/admin/reference-data/cities"
            data = {
                "kind": "cities",
                "code": "minsk",
                "name_ru": "Минск",
                "name_en": "Minsk",
                "timezone": "Europe/Minsk",
            }
        case "domains":
            path = "/admin/reference-data/email-domains"
            data = {
                "kind": "email-domains",
                "domain": "campus.example",
                "account_type": "employee",
                "active": True,
            }
        case "assign_role":
            path = f"/admin/users/{owner.tokens['user']['id']}/roles"
            data = {"role": "moderator"}
        case _:
            raise AssertionError(case.probe)
    response = await call(actor, "POST", path, data)
    assert_status(response, 201 if case.grant == Grant.YES else 403)


async def audit_dashboard(case: Case, actor: Account, owner: Account) -> None:
    del owner
    response = await actor.auth.client.get(
        f"/api/v1/admin/{case.probe}", headers=actor.headers
    )
    assert_status(response, 200 if case.grant == Grant.YES else 403)
    if case.grant == Grant.YES:
        if case.probe == "dashboard":
            assert response.json()["ai"]
        else:
            assert response.json()["items"] == []


@pytest.mark.parametrize(
    "case",
    [
        pytest.param(
            case,
            id=case.id,
            marks=pytest.mark.skip(
                reason=f"Not implemented: #{case.issue} ({case.probe})"
            )
            if case.issue
            else pytest.mark.xfail(
                strict=True,
                raises=AssertionError,
                reason=f"Permission regression: #{KNOWN_FAILURES[case.id]}",
            )
            if case.id in KNOWN_FAILURES
            else (),
        )
        for case in cases()
    ],
)
async def test_role_action(case: Case, actor: Account, owner: Account) -> None:
    if case.probe in {"attached_chat", "attached_complaint"}:
        await read_attached_chat(case, actor, owner)
        return
    if case.action == "follow_personal_page":
        base = "/community-pages"
        target = actor if case.probe == "publish" else owner
        opened = await call(
            actor, "PUT", f"{base}/personal/{target.tokens['user']['id']}"
        )
        assert_status(opened, 200)
        if case.probe == "follow":
            result = await call(
                actor, "PUT", f"{base}/{opened.json()['id']}/subscription"
            )
            assert_status(result, 204 if case.grant == Grant.YES else 403)
            return
        path = f"{base}/{opened.json()['id']}/posts"
        result = await call(actor, "POST", path, {"body": "News"})
        assert_status(result, 201 if case.grant == Grant.YES else 403)
        return
    probes = {
        "publish_respond": publish_respond,
        "student_feed": student_feed,
        "finish_review": finish_review,
        "message": messaging,
        "administrate": administrate,
        "complain_dispute_appeal": appeal if case.probe == "appeal" else complain,
        "hide": hide_content,
        "moderate": block_account if case.probe == "block" else moderate_complaint,
        "review_appeal": review_appeal,
        "audit_dashboard_export": audit_dashboard,
    }
    await probes[case.action](case, actor, owner)
