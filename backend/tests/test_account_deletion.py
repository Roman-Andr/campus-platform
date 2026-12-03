"""Account deletion across HTTP, Taskiq, PostgreSQL and object storage."""

import asyncio
from datetime import timedelta
from uuid import UUID, uuid4

import pytest
import time_machine
from sqlalchemy import func, select, update
from taskiq import InMemoryBroker

from campus.core import clock
from campus.core.mail import MAIL_TOPIC
from campus.core.outbox import OutboxMessage
from campus.core.storage import Storage, storage_io
from campus.core.tasks import configure_broker, kick
from campus.modules.account_deletion import (
    ACCOUNT_DELETION_TASK,
    anonymize_due_accounts,
    register_deletion_task,
)
from campus.modules.files import File
from campus.modules.identity import Role, Session, SkillTag, User, UserEmail, UserSkill
from campus.modules.listings import Interaction, Listing, PaymentClaim
from campus.modules.moderation.models import Dispute
from campus.modules.reputation.models import NoShowMark, Review
from tests.test_identity import Auth, refresh
from tests.test_listing_purchase import join, publish_purchase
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
from tests.test_loan import loan
from tests.test_moderation_admin import assert_problem, call, sign_in
from tests.test_photos import rustfs, storage
from tests.test_profile import Account, Places
from tests.test_sanctions import block_account, moderator, uid

__all__ = ["auth", "borrower", "moderator", "owner", "places", "rustfs", "storage"]

PATH = "/me/account-deletion"


@pytest.fixture(autouse=True)
def allow_time_travel(auth: Auth) -> None:
    auth.settings = auth.settings.model_copy(
        update={
            "access_token_ttl": timedelta(days=60),
            "refresh_token_ttl": timedelta(days=60),
        }
    )
    auth.app.state.settings = auth.settings


async def run_deletion(auth: Auth) -> int:
    return await anonymize_due_accounts(auth.app.state.session_factory, auth.settings)


async def test_pending_blocks_publication_and_response_until_cancelled(
    owner: Account, borrower: Account
) -> None:
    listing = await publish(borrower)
    with time_machine.travel(clock.now(), tick=False) as travel:
        first, second = await asyncio.gather(
            call(owner, "POST", PATH), call(owner, "POST", PATH)
        )
        assert first.status_code == second.status_code == 200
        assert first.json() == second.json()
        key = str(uuid4())
        same = await call(owner, "POST", PATH, key=key)
        replay = await call(owner, "POST", PATH, key=key)
        assert replay.json() == same.json() == first.json()
        assert replay.headers["Idempotent-Replayed"] == "true"
        assert_problem(
            await request(owner, "POST", "/giveaways", {}),
            403,
            "account_deletion_pending",
        )
        assert_problem(await reserve(owner, listing), 403, "account_deletion_pending")
        assert (await owner.me()).status_code == 200
        travel.shift(timedelta(days=29))
        assert await run_deletion(owner.auth) == 0
        cancelled = await call(owner, "DELETE", PATH)
        assert cancelled.json() == {"scheduled_at": None, "postponed": False}
        travel.shift(timedelta(days=2))
        assert await run_deletion(owner.auth) == 0
        assert (await owner.me()).json()["first_name"] == "Иван"
        assert (await publish(owner))["status"] == "active"


@pytest.mark.parametrize(
    ("kind", "as_owner", "code"),
    [
        ("loan", False, "issued_loan"),
        ("loan", True, "issued_loan"),
        ("purchase", False, "paid_purchase"),
        ("purchase", True, "paid_purchase"),
        ("dispute", False, "open_dispute"),
    ],
)
async def test_outstanding_obligations(
    owner: Account, borrower: Account, kind: str, *, as_owner: bool, code: str
) -> None:
    db = owner.auth.db
    path = "interactions"
    if kind == "loan":
        listing, body = await loan(owner, borrower)
        interaction = await db.get_one(Interaction, UUID(body["id"]))
        interaction.stage = "issued"
        interaction.return_due_at = clock.now() + timedelta(days=7)
        object_id = interaction.id
    elif kind == "purchase":
        listing = await publish_purchase(owner)
        share = await join(borrower, listing, 2)
        assert share.status_code == 201, share.text
        object_id = UUID(share.json()["id"])
        db.add(
            PaymentClaim(
                listing_id=UUID(listing["id"]),
                interaction_id=object_id,
                participant_id=uid(borrower),
            )
        )
    else:
        listing = await publish(owner)
        reservation = await reserve(borrower, listing)
        assert reservation.status_code == 201
        dispute = Dispute(
            listing_id=UUID(listing["id"]),
            interaction_id=UUID(reservation.json()["id"]),
            opened_by_id=uid(owner),
            event_at=clock.now(),
        )
        db.add(dispute)
        await db.flush()
        object_id = dispute.id
        path = "disputes"
    await db.commit()
    target = owner if as_owner else borrower
    response = await call(target, "POST", PATH)
    assert_problem(response, 409, "account_deletion_obligations")
    assert response.json()["errors"] == [
        {"code": code, "detail": listing["title"], "pointer": f"/{path}/{object_id}"},
    ]
    assert (await call(target, "GET", PATH)).json()["scheduled_at"] is None


async def test_new_obligation_postpones_once_then_resumes(
    owner: Account, borrower: Account
) -> None:
    _, body = await loan(owner, borrower)
    db = owner.auth.db
    with time_machine.travel(clock.now(), tick=False) as travel:
        response = await call(borrower, "POST", PATH)
        assert response.status_code == 200
        interaction = await db.get_one(Interaction, UUID(body["id"]))
        interaction.stage = "issued"
        interaction.return_due_at = clock.now() + timedelta(days=35)
        await db.commit()
        travel.shift(timedelta(days=30))
        assert await run_deletion(owner.auth) == 0
        assert (await call(borrower, "GET", PATH)).json() == {
            "scheduled_at": response.json()["scheduled_at"],
            "postponed": True,
        }
        for _ in range(2):
            travel.shift(owner.auth.settings.account_deletion_retry)
            assert await run_deletion(owner.auth) == 0
        count = await db.scalar(
            select(func.count())
            .select_from(OutboxMessage)
            .where(
                OutboxMessage.topic == MAIL_TOPIC,
                OutboxMessage.payload["subject"].as_string()
                == "Удаление аккаунта отложено",
            )
        )
        assert count == 1
        interaction.status = "completed"
        interaction.stage = None
        interaction.return_due_at = None
        await db.commit()
        travel.shift(owner.auth.settings.account_deletion_retry)
        assert await run_deletion(owner.auth) == 1
        assert await run_deletion(owner.auth) == 0


async def test_due_task_erases_private_data_and_keeps_history(  # noqa: PLR0915 - end-to-end acceptance
    owner: Account, borrower: Account, storage: Storage
) -> None:
    auth = owner.auth
    db = auth.db
    deleted_id = uid(owner)
    listing = await publish(owner)
    reservation = await reserve(borrower, listing)
    assert reservation.status_code == 201, reservation.text
    interaction_id = UUID(reservation.json()["id"])
    assert (
        await move(owner, listing, reservation.json(), "accepted")
    ).status_code == 200
    reviewed_listing = await publish(borrower)
    reviewed = await reserve(owner, reviewed_listing)
    assert reviewed.status_code == 201, reviewed.text
    reviewed_interaction = await db.get_one(Interaction, UUID(reviewed.json()["id"]))
    reviewed_interaction.status = "completed"
    db.add(
        Review(
            listing_id=UUID(reviewed_listing["id"]),
            interaction_id=reviewed_interaction.id,
            author_id=deleted_id,
            subject_id=uid(borrower),
            kind="giveaway",
            rating=5,
            text="Thank you",
            reveal_at=clock.now(),
            published_at=clock.now(),
        )
    )
    await db.commit()

    chat = await call(owner, "POST", "/chats", {"recipient_id": str(uid(borrower))})
    assert chat.status_code == 201, chat.text
    chat_path = f"/chats/{chat.json()['id']}"
    message = await call(
        owner,
        "POST",
        chat_path + "/messages",
        {"client_id": str(uuid4()), "text": "See you on campus"},
    )
    assert message.status_code == 201, message.text
    photo = File(
        owner_id=deleted_id,
        profile_user_id=deleted_id,
        purpose="profile_photo",
        status="ready",
        key=f"test/{uuid4()}",
        upload_expires_at=clock.now(),
        expires_at=clock.now(),
    )
    db.add(photo)
    tag = SkillTag(code="account-delete-test", name_en="Dance", name_ru="Танцы")
    db.add(tag)
    await db.flush()
    db.add(UserSkill(user_id=deleted_id, tag_id=tag.id, kind="can"))
    await db.commit()
    photo_id, photo_key = photo.id, photo.key
    for suffix in ("/source", "/photo", "/preview"):
        await storage_io(storage.write, photo_key + suffix, b"personal photo")

    with time_machine.travel(clock.now(), tick=False) as travel:
        response = await call(owner, "POST", PATH)
        assert response.status_code == 200, response.text
        due = clock.now() + timedelta(days=30)
        travel.move_to(due - timedelta(microseconds=1))
        assert await run_deletion(auth) == 0
        travel.move_to(due)
        broker = InMemoryBroker()
        configure_broker(broker, auth.settings)
        register_deletion_task(broker, auth.settings)
        broker.is_worker_process = True
        await broker.startup()
        try:
            await kick(broker, ACCOUNT_DELETION_TASK)
            await broker.wait_all()
        finally:
            await broker.shutdown()
        assert await run_deletion(auth) == 0

        db.expire_all()
        account = await db.get_one(User, deleted_id)
        assert account.anonymized_at == due
        assert (account.first_name, account.last_name, account.city_id) == (
            "Deleted user",
            "",
            None,
        )
        assert account.email == f"{deleted_id}@deleted.invalid"
        for table in (Session, UserEmail, UserSkill):
            assert (
                await db.scalar(select(table).where(table.user_id == deleted_id))
                is None
            )
        assert await db.get(File, photo_id) is None
        for suffix in ("/source", "/photo", "/preview"):
            result = await asyncio.to_thread(
                storage.client.list_objects_v2,
                Bucket=auth.settings.s3_bucket,
                Prefix=f"{photo_key}{suffix}",
            )
            assert result["KeyCount"] == 0
        cancelled = await db.get_one(Interaction, interaction_id)
        assert (cancelled.status, cancelled.cancelled_by, cancelled.late_cancelled) == (
            "cancelled",
            "system",
            False,
        )
        assert (
            await db.scalar(
                select(NoShowMark.id).where(NoShowMark.interaction_id == interaction_id)
            )
            is None
        )
        retired = await db.get_one(Listing, UUID(listing["id"]))
        assert (retired.status, retired.description) == ("hidden", "")
        await db.rollback()

        assert_problem(await owner.me(), 401, "unauthorized")
        assert_problem(
            await refresh(auth, owner.tokens["refresh_token"]),
            401,
            "refresh_token_invalid",
        )
        received = await call(borrower, "GET", chat_path)
        assert received.status_code == 200, received.text
        assert received.json()["last_message"]["text"] == "See you on campus"
        assert {p["first_name"] for p in received.json()["participants"]} == {
            "Иван",
            "Удалённый пользователь",
        }
        reviews = await call(borrower, "GET", f"/users/{uid(borrower)}/reviews")
        assert reviews.json()["items"][0]["author_name"] == "Удалённый пользователь"


async def test_blocked_session_can_manage_own_deletion(
    owner: Account, moderator: Account
) -> None:
    await block_account(moderator, owner)
    assert_problem(await owner.me(), 401, "unauthorized")
    restricted = Account(owner.auth, await owner.auth.login())
    assert_problem(await restricted.me(), 403, "account_blocked")
    assert (await call(restricted, "POST", PATH)).status_code == 200
    assert (await call(restricted, "GET", PATH)).json()["scheduled_at"] is not None
    assert (await call(restricted, "DELETE", PATH)).status_code == 200


@pytest.mark.parametrize("account_type", ["alumni", "former_employee"])
async def test_inactive_retention(owner: Account, account_type: str) -> None:
    auth = owner.auth
    user_id = uid(owner)
    with time_machine.travel(clock.now(), tick=False) as travel:
        await auth.db.execute(
            update(User)
            .where(User.id == user_id)
            .values(
                account_type=account_type,
                last_sign_in_at=clock.now()
                - auth.settings.inactive_account_retention
                + timedelta(seconds=1),
            )
        )
        await auth.db.commit()
        assert await run_deletion(auth) == 0
        travel.shift(timedelta(seconds=1))
        assert await run_deletion(auth) == 1
        assert await run_deletion(auth) == 0


@pytest.mark.parametrize(
    ("account_type", "role"),
    [
        ("student", None),
        ("employee", None),
        ("alumni", None),
        ("former_employee", None),
        ("student", Role.HEADMAN),
        ("employee", Role.MODERATOR),
        ("employee", Role.ADMINISTRATOR),
    ],
)
async def test_deletion_is_self_service_for_each_role(
    auth: Auth, places: Places, account_type: str, role: Role | None
) -> None:
    user = await sign_in(
        auth,
        "privacy@university.example",
        role=role,
        account_type=account_type,
        places=places,
    )
    assert (await call(user, "GET", PATH)).json()["scheduled_at"] is None
    assert (await call(user, "POST", PATH)).status_code == 200
    assert (await call(user, "DELETE", PATH)).json()["scheduled_at"] is None


async def test_anonymous_cannot_manage_deletion(auth: Auth) -> None:
    for method in ("GET", "POST", "DELETE"):
        response = await auth.client.request(
            method, f"/api/v1{PATH}", headers={"Idempotency-Key": str(uuid4())}
        )
        assert_problem(response, 401, "unauthorized")
