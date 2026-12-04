"""Data export behavior against the real HTTP, PostgreSQL and RustFS paths."""

import asyncio
import json
from datetime import datetime, timedelta
from pathlib import Path
from urllib.parse import parse_qs, urlsplit
from uuid import UUID, uuid4

import httpx2
import pytest
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncEngine

from campus import modules
from campus.core import clock
from campus.core.data_export import archive_model, build_archive
from campus.core.db import create_session_factory
from campus.core.mail import MAIL_TOPIC
from campus.core.outbox import OutboxMessage
from campus.core.storage import Storage
from campus.modules.account_deletion import anonymize_due_accounts
from campus.modules.data_exports import DataExport, process_data_exports
from campus.modules.identity import (
    AccountBlock,
    DocumentKind,
    Role,
    UserEmail,
    publish_document,
)
from campus.modules.reputation import Review
from tests.test_chat import create_chat, send_message
from tests.test_identity import EMAIL, Auth, refresh
from tests.test_listings import auth, borrower, owner, places, publish, reserve
from tests.test_moderation_admin import assert_problem, call, sign_in
from tests.test_photos import rustfs, storage
from tests.test_profile import Account, Places

__all__ = ["auth", "borrower", "owner", "places", "rustfs", "storage"]

ROOT = "/me/data-exports"
OTHER_EMAIL = "borrower@university.example"


def uid(account: Account) -> UUID:
    return UUID(account.tokens["user"]["id"])


async def process(auth: Auth) -> None:
    assert isinstance(auth.db.bind, AsyncEngine)
    await process_data_exports(create_session_factory(auth.db.bind), auth.settings)


def test_documented_archive_schema_matches_modules() -> None:
    modules.import_all()
    path = Path(__file__).parents[2] / "docs" / "data-export.schema.json"
    schema = json.loads(path.read_text())
    assert schema.pop("$schema") == "https://json-schema.org/draft/2020-12/schema"
    assert schema == archive_model().model_json_schema()


async def test_simultaneous_requests_are_one_export(
    owner: Account,
    borrower: Account,
    storage: Storage,
) -> None:
    responses = await asyncio.gather(
        *(
            call(owner, "POST", ROOT, headers={"Accept-Language": "en"})
            for _ in range(4)
        )
    )
    assert all(response.status_code == 202 for response in responses)
    created = responses[0].json()
    assert created["status"] == "pending"
    assert all(response.json() == created for response in responses)
    auth = owner.auth
    assert await auth.db.scalar(select(func.count()).select_from(DataExport)) == 1
    await auth.db.rollback()
    download = f"{ROOT}/{created['id']}/download"
    assert_problem(await call(owner, "GET", download), 404, "not_found")

    # Two Taskiq workers may receive overlapping ticks.
    await asyncio.gather(process(auth), process(auth))
    await process(auth)
    rows = await auth.db.scalars(
        select(OutboxMessage).where(
            OutboxMessage.topic == MAIL_TOPIC,
            OutboxMessage.payload["subject"].astext
            == "Your Campus data export is ready",
        )
    )
    assert [row.payload["to"] for row in rows] == [EMAIL]
    await auth.db.rollback()
    listing = await call(owner, "GET", ROOT)
    assert listing.json()["items"][0]["status"] == "ready"
    assert (await call(borrower, "GET", ROOT)).json()["items"] == []
    assert_problem(await call(borrower, "GET", download), 404, "not_found")
    assert_problem(await auth.client.get(f"/api/v1{download}"), 401, "unauthorized")

    archives = storage.client.list_objects_v2(Bucket=auth.settings.s3_bucket)
    assert archives["KeyCount"] == 1


async def _seed_sections(owner: Account, borrower: Account) -> tuple[str, str]:
    listing = await publish(owner)
    reserved = await reserve(borrower, listing)
    assert reserved.status_code == 201, reserved.text
    interaction = reserved.json()["id"]
    created_chat = await create_chat(owner, borrower)
    assert created_chat.status_code == 201, created_chat.text
    chat_id = created_chat.json()["id"]
    for author, text in (
        (owner, f"My own message to {OTHER_EMAIL} from {EMAIL}"),
        (borrower, "Other participant private message"),
    ):
        message = await send_message(author, chat_id, text)
        assert message.status_code == 201, message.text

    db = owner.auth.db
    now = clock.now()
    db.add(
        UserEmail(
            user_id=uid(owner),
            email="private@personal.example",
            kind="backup",
            verified_at=now,
        )
    )
    for author, subject in ((owner, borrower), (borrower, owner)):
        db.add(
            Review(
                author_id=uid(author),
                subject_id=uid(subject),
                listing_id=UUID(listing["id"]),
                interaction_id=UUID(interaction),
                kind="giveaway",
                rating=5,
                text=f"Review mentions {OTHER_EMAIL}",
                reveal_at=now,
                published_at=now,
            )
        )
    await db.commit()
    return listing["id"], interaction


async def test_saved_search_export_contains_only_owner_data(
    owner: Account, borrower: Account
) -> None:
    prefix = "x" * 110
    saved = await call(
        owner,
        "POST",
        "/saved-searches",
        {"name": f"{prefix} b@c.de", "filters": {"q": "bike"}},
    )
    assert saved.status_code == 201, saved.text
    other_search = await call(
        borrower,
        "POST",
        "/saved-searches",
        {"name": "Other participant search", "filters": {}},
    )
    assert other_search.status_code == 201, other_search.text
    archive = json.loads(await build_archive(owner.auth.db, uid(owner), {EMAIL}))
    assert archive["saved_searches"] == [
        {**saved.json(), "name": f"{prefix} [redacted]"}
    ]


async def test_sections_and_expiry(
    owner: Account, borrower: Account, storage: Storage, monkeypatch: pytest.MonkeyPatch
) -> None:
    listing_id, interaction_id = await _seed_sections(owner, borrower)
    auth = owner.auth
    key = str(uuid4())
    created = await call(
        owner, "POST", ROOT, key=key, headers={"Accept-Language": "ru"}
    )
    assert created.status_code == 202, created.text
    path = f"{ROOT}/{created.json()['id']}/download"

    # RustFS validates S3 signatures against real time. Control Campus time only.
    current_time = clock.now()
    monkeypatch.setattr(clock, "now", lambda: current_time)
    await process(auth)
    response = await call(owner, "GET", ROOT)
    item = response.json()["items"][0]
    assert datetime.fromisoformat(item["expires_at"]) == current_time + timedelta(
        days=7
    )
    signed = await call(owner, "GET", path)
    assert signed.status_code == 200, signed.text
    assert signed.headers["Cache-Control"] == "private, no-store"
    url = signed.json()["url"]
    query = parse_qs(urlsplit(url).query)
    assert int(query["X-Amz-Expires"][0]) == 7 * 24 * 60 * 60

    async with httpx2.AsyncClient() as client:
        result = await client.get(url)
        assert result.status_code == 200, result.text
        assert (
            result.headers["content-disposition"]
            == 'attachment; filename="campus-data.json"'
        )
        archive_model().model_validate(result.json())
        archive = result.json()
        assert archive["schema_version"] == 1
        assert archive["profile"]["id"] == str(uid(owner))
        assert {address["email"] for address in archive["profile"]["addresses"]} == {
            EMAIL,
            "private@personal.example",
        }
        assert len(archive["consents"]) >= 3
        assert {row["id"] for row in archive["listings"]} == {listing_id}
        assert archive["interactions"][0]["id"] == interaction_id
        assert archive["interactions"][0]["chronology"]
        assert {row["direction"] for row in archive["reviews"]} == {
            "written",
            "received",
        }
        assert [row["text"] for row in archive["messages"]] == [
            f"My own message to [redacted] from {EMAIL}"
        ]
        assert OTHER_EMAIL not in result.text
        assert "Other participant private message" not in result.text

        replay = await call(owner, "POST", ROOT, key=key)
        assert replay.json() == created.json()
        assert replay.headers["Idempotent-Replayed"] == "true"

        current_time += timedelta(days=7)
        fresh = await refresh(auth, owner.tokens["refresh_token"])
        assert fresh.status_code == 200, fresh.text
        owner = Account(auth, fresh.json())
        assert_problem(await call(owner, "GET", path), 404, "not_found")
        await process(auth)
        assert (await call(owner, "GET", ROOT)).json()["items"][0][
            "status"
        ] == "expired"
        assert (await client.get(url)).status_code == 404

    archives = storage.client.list_objects_v2(Bucket=auth.settings.s3_bucket)
    assert archives["KeyCount"] == 0


@pytest.mark.parametrize(
    "role", [None, Role.HEADMAN, Role.MODERATOR, Role.ADMINISTRATOR]
)
async def test_restricted_accounts_keep_owner_access(
    auth: Auth, places: Places, storage: Storage, role: Role | None
) -> None:
    account = await sign_in(auth, EMAIL, role=role, places=places)
    await publish_document(
        auth.db, DocumentKind.RULES, text_ru="Новые правила", text_en="New rules"
    )
    await auth.db.commit()
    assert_problem(await account.me(), 403, "consent_required")
    missing_key = await auth.client.post(f"/api/v1{ROOT}", headers=account.headers)
    assert_problem(missing_key, 400, "idempotency_key_missing")
    requested = await call(account, "POST", ROOT)
    assert requested.status_code == 202, requested.text
    download = f"{ROOT}/{requested.json()['id']}/download"
    await process(auth)
    assert (await call(account, "GET", download)).status_code == 200

    auth.db.add(
        AccountBlock(
            user_id=uid(account),
            actor_id=uid(account),
            decision_id=uuid4(),
            reason="Blocked",
        )
    )
    await auth.db.commit()
    assert_problem(await account.me(), 403, "account_blocked")
    assert (await call(account, "POST", ROOT)).status_code == 202
    assert len((await call(account, "GET", ROOT)).json()["items"]) == 2
    assert (await call(account, "GET", download)).status_code == 200
    assert (
        storage.client.list_objects_v2(Bucket=auth.settings.s3_bucket)["KeyCount"] == 1
    )


async def test_failed_upload_is_cleaned_up_and_can_be_requested_again(
    owner: Account, storage: Storage, monkeypatch: pytest.MonkeyPatch
) -> None:
    auth = owner.auth
    auth.settings = auth.settings.model_copy(update={"job_max_attempts": 1})
    first = await call(owner, "POST", ROOT)
    assert first.status_code == 202
    failed_id = first.json()["id"]
    write = Storage.write_json_archive

    def interrupted_upload(store: Storage, key: str, data: bytes) -> None:
        write(store, key, data)
        raise TimeoutError("Lost the upload acknowledgement")

    with monkeypatch.context() as patch:
        patch.setattr(Storage, "write_json_archive", interrupted_upload)
        await process(auth)

    items = (await call(owner, "GET", ROOT)).json()["items"]
    assert items[0]["status"] == "failed"
    assert_problem(
        await call(owner, "GET", f"{ROOT}/{failed_id}/download"), 404, "not_found"
    )
    assert (
        storage.client.list_objects_v2(Bucket=auth.settings.s3_bucket)["KeyCount"] == 0
    )

    second = await call(owner, "POST", ROOT)
    assert second.status_code == 202
    assert second.json()["id"] != failed_id
    await process(auth)
    ready_id = second.json()["id"]
    assert (await call(owner, "GET", f"{ROOT}/{ready_id}/download")).status_code == 200


async def test_account_anonymization_erases_exports(
    owner: Account, storage: Storage, monkeypatch: pytest.MonkeyPatch
) -> None:
    auth = owner.auth
    created = await call(owner, "POST", ROOT)
    await process(auth)
    export_id = created.json()["id"]
    signed = await call(owner, "GET", f"{ROOT}/{export_id}/download")
    assert signed.status_code == 200, signed.text
    assert (await call(owner, "POST", ROOT)).json()["status"] == "pending"

    scheduled = await call(owner, "POST", "/me/account-deletion")
    assert scheduled.status_code == 200, scheduled.text
    due = datetime.fromisoformat(scheduled.json()["scheduled_at"])
    monkeypatch.setattr(clock, "now", lambda: due)
    assert (
        await anonymize_due_accounts(auth.app.state.session_factory, auth.settings) == 1
    )
    await process(auth)

    assert await auth.db.scalar(select(func.count()).select_from(DataExport)) == 0
    archives = storage.client.list_objects_v2(Bucket=auth.settings.s3_bucket)
    assert archives["KeyCount"] == 0
    async with httpx2.AsyncClient() as client:
        assert (await client.get(signed.json()["url"])).status_code == 404
