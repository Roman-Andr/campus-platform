"""Case-scoped moderation correspondence and its audit on PostgreSQL."""

import asyncio
from datetime import timedelta
from typing import Any
from uuid import UUID, uuid4

import httpx2
import pytest
import time_machine
from sqlalchemy import delete, select, text, update
from sqlalchemy.exc import DBAPIError
from sqlalchemy.ext.asyncio import AsyncEngine

from campus.core import clock
from campus.core.audit import (
    CONVERSATION_ACCESS,
    AuditRecord,
    record_conversation_access,
)
from campus.core.config import Settings
from campus.core.db import create_session_factory
from campus.modules.chat import ChatMessageSnapshot, purge_message_versions, retention
from campus.modules.identity import RoleAssignment
from campus.modules.moderation import DisputeAction, DisputeKind, conversation_api
from tests.test_chat import create_chat, send_message
from tests.test_chat_message_admin import add_photo, edit, remove, send
from tests.test_complaints import (
    administrator,
    assert_problem,
    auth,
    borrower,
    case_of,
    complain,
    long_lived_access,
    moderator,
    owner,
    places,
    reason,
)
from tests.test_complaints import (
    decide as decide_complaint,
)
from tests.test_disputes import decide as decide_dispute
from tests.test_disputes import open_case
from tests.test_identity import Auth
from tests.test_no_show import mark, scheduled
from tests.test_profile import Account
from tests.test_qr import user_id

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

ADMIN = "/api/v1/admin"
PHOTO = b"processed jpeg"
AUDIT_FAILURE = """
CREATE FUNCTION fixture_reject_conversation_audit() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.action = 'moderation.conversation.view' THEN
        RAISE EXCEPTION 'audit writes unavailable';
    END IF;
    RETURN NEW;
END
$$
"""


class PhotoStorage:
    def __init__(self, _settings: Settings) -> None:
        pass

    def read(self, key: str) -> bytes:
        assert key.startswith("photos/")
        assert key.endswith("/photo")
        return PHOTO

    def delete(self, key: str) -> None:
        assert key.endswith("/source")


async def get(account: Account, path: str) -> httpx2.Response:
    return await account.auth.client.get(path, headers=account.headers)


def complaint_path(complaint: dict[str, Any]) -> str:
    return (
        f"{ADMIN}/complaint-cases/{complaint['case_id']}"
        f"/complaints/{complaint['id']}/messages"
    )


async def records(auth: Auth) -> list[AuditRecord]:
    await auth.db.rollback()
    return list(
        await auth.db.scalars(
            select(AuditRecord)
            .where(AuditRecord.action == CONVERSATION_ACCESS)
            .order_by(AuditRecord.id)
        )
    )


async def test_complaint_snapshot_reads_audit_and_revoke_saved_downloads(  # noqa: PLR0913, PLR0917, PLR0915 - workflow
    auth: Auth,
    engine: AsyncEngine,
    owner: Account,
    borrower: Account,
    moderator: Account,
    administrator: Account,
    reason: str,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(conversation_api, "Storage", PhotoStorage)
    monkeypatch.setattr(retention, "Storage", PhotoStorage)
    chat_id = (await create_chat(owner, borrower)).json()["id"]
    file_id = (await add_photo(auth, UUID(chat_id), user_id(owner))).id
    sent = await send(owner, chat_id, "original evidence", photo_ids=[file_id])
    assert sent.status_code == 201, sent.text
    message_id = sent.json()["id"]
    neighbor = await send_message(owner, chat_id, "private neighboring message")
    other = await complain(borrower, "message", neighbor.json()["id"], reason)
    assert other.status_code == 201, other.text
    filed = await complain(borrower, "message", message_id, reason)
    assert filed.status_code == 201, filed.text
    case = filed.json()
    path = complaint_path(case)
    detail_path = f"{path}/{chat_id}/{message_id}"
    photo_path = f"{detail_path}/photos/{file_id}"

    assert (
        await edit(owner, chat_id, UUID(message_id), "new version")
    ).status_code == 200
    assert (await remove(owner, chat_id, UUID(message_id))).status_code == 204
    with time_machine.travel(
        clock.now() + auth.settings.chat_message_version_retention, tick=False
    ):
        await auth.db.rollback()
        purged = await purge_message_versions(
            create_session_factory(engine), auth.settings
        )
        assert purged["versions"] == 2
        assert purged["protected"] == 1
        listed, detail = await asyncio.gather(
            get(moderator, path), get(administrator, detail_path)
        )
        assert listed.status_code == detail.status_code == 200
        assert listed.headers["cache-control"] == "private, no-store"
        [snapshot] = listed.json()["items"]
        assert snapshot["text"] == "original evidence"
        assert snapshot["version"] == 1
        assert detail.json() == {**snapshot, "photo_ids": [str(file_id)]}
        download = await get(moderator, photo_path)
        assert download.status_code == 200, download.text
        assert download.content == PHOTO
        assert download.headers["content-type"] == "image/jpeg"
        assert download.headers["cache-control"] == "private, no-store"

        for invalid in (
            path.replace(case["case_id"], other.json()["case_id"]),
            path.replace(case["id"], other.json()["id"]),
            f"{path}/{uuid4()}/{message_id}",
            f"{path}/{chat_id}/{neighbor.json()['id']}",
            f"{detail_path}/photos/{uuid4()}",
        ):
            denied = await get(moderator, invalid)
            assert_problem(denied, 404, "not_found")

        accesses = await records(auth)
        assert len(accesses) == 3
        for entry in accesses:
            assert entry.object_type == "complaint"
            assert str(entry.object_id) == case["id"]
            assert entry.reason == f"complaint:{case['id']}"
            assert set(entry.participant_ids) == {user_id(owner), user_id(borrower)}
            assert entry.details is not None
            assert entry.details["message_count"] == 1
            assert entry.details["first_message_id"] == message_id
            assert entry.details["last_message_id"] == message_id
        by_access = {
            entry.details["access"]: entry for entry in accesses if entry.details
        }
        assert set(by_access) == {"list", "detail", "download"}
        assert by_access["download"].details == {
            "access": "download",
            "file_id": str(file_id),
            "first_message_id": message_id,
            "last_message_id": message_id,
            "message_count": 1,
        }

        await auth.db.execute(
            delete(RoleAssignment).where(RoleAssignment.user_id == user_id(moderator))
        )
        await auth.db.commit()
        assert_problem(await get(moderator, photo_path), 403, "forbidden")
        version = (await case_of(administrator, case["case_id"]))["version"]
        decided = await decide_complaint(
            administrator, case["case_id"], "dismiss", version
        )
        assert decided.status_code == 200, decided.text
        assert_problem(await get(administrator, photo_path), 404, "not_found")
        assert len(await records(auth)) == 3

    with pytest.raises(DBAPIError, match="Complaint chat evidence is immutable"):
        await auth.db.execute(
            update(ChatMessageSnapshot)
            .where(ChatMessageSnapshot.complaint_id == UUID(case["id"]))
            .values(text="attempted rewrite")
        )
    await auth.db.rollback()


async def test_dispute_reads_exact_interaction_chat(  # noqa: PLR0915 - full case workflow
    auth: Auth,
    owner: Account,
    borrower: Account,
    moderator: Account,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(conversation_api, "Storage", PhotoStorage)
    now = clock.now()
    meeting = now + timedelta(hours=2)
    listing, interaction = await scheduled(owner, borrower, meeting)
    chat = await create_chat(owner, borrower, interaction_id=interaction["id"])
    assert chat.status_code == 201, chat.text
    chat_id = chat.json()["id"]
    personal = (await create_chat(owner, borrower)).json()["id"]
    listing_chat = (
        await create_chat(owner, borrower, listing_id=listing["id"])
    ).json()["id"]
    foreign = (await send_message(owner, personal, "private chat")).json()["id"]
    other = (await send_message(owner, listing_chat, "listing chat")).json()["id"]
    file_id = (await add_photo(auth, UUID(chat_id), user_id(owner))).id
    first = await send(owner, chat_id, "old text", photo_ids=[file_id])
    assert first.status_code == 201, first.text
    first_id = first.json()["id"]
    second = await send_message(borrower, chat_id, "second")
    second_id = second.json()["id"]
    hidden = (await send_message(owner, chat_id, "deleted")).json()["id"]
    assert (
        await edit(owner, chat_id, UUID(first_id), "visible text")
    ).status_code == 200
    assert (await remove(owner, chat_id, UUID(hidden))).status_code == 204

    with time_machine.travel(meeting + timedelta(days=2), tick=False):
        assert (
            await mark(owner, listing, interaction, "did not come")
        ).status_code == 200
        opened = await open_case(borrower, DisputeKind.NO_SHOW, listing, interaction)
        assert opened.status_code == 201, opened.text
        dispute_id = opened.json()["id"]
        path = f"{ADMIN}/disputes/{dispute_id}/chat/messages"
        page = await get(moderator, f"{path}?size=1")
        assert page.status_code == 200, page.text
        assert [row["id"] for row in page.json()["items"]] == [second_id]
        next_page = await get(
            moderator, f"{path}?size=1&cursor={page.json()['next_page']}"
        )
        assert next_page.status_code == 200, next_page.text
        [message] = next_page.json()["items"]
        assert message["text"] == "visible text"
        assert message["version"] == 2
        assert message["chat_id"] == chat_id
        assert next_page.json()["next_page"] is None
        detail = f"{path}/{chat_id}/{first_id}"
        assert (await get(moderator, detail)).json() == {
            **message,
            "photo_ids": [str(file_id)],
        }
        assert (await get(moderator, f"{detail}/photos/{file_id}")).content == PHOTO
        for invalid in (
            f"{path}/{personal}/{foreign}",
            f"{path}/{listing_chat}/{other}",
            f"{path}/{chat_id}/{foreign}",
            f"{path}/{chat_id}/{hidden}",
            f"{path}/{chat_id}/{second_id}/photos/{file_id}",
        ):
            assert_problem(await get(moderator, invalid), 404, "not_found")
        assert_problem(await get(borrower, path), 403, "forbidden")

        accesses = await records(auth)
        assert len(accesses) == 4
        assert all(entry.reason == f"dispute:{dispute_id}" for entry in accesses)

        async def audit_during_edit(*args: Any, **kwargs: Any) -> AuditRecord:
            recorded = await record_conversation_access(*args, **kwargs)
            changed = await edit(owner, chat_id, UUID(first_id), "edited concurrently")
            assert changed.status_code == 200, changed.text
            return recorded

        with monkeypatch.context() as patch:
            patch.setattr(
                conversation_api, "record_conversation_access", audit_during_edit
            )
            changed_history = await get(moderator, path)
        assert_problem(changed_history, 409, "moderation_history_changed")
        assert len(await records(auth)) == 4

        decided = await decide_dispute(moderator, dispute_id, DisputeAction.KEEP)
        assert decided.status_code == 200, decided.text
        assert_problem(await get(moderator, path), 404, "not_found")
        assert_problem(
            await get(moderator, f"{detail}/photos/{file_id}"), 404, "not_found"
        )


@pytest.mark.parametrize("deferred", [False, True])
async def test_audit_failure_blocks_response_before_send(  # noqa: PLR0913, PLR0917 - actors and failure point
    auth: Auth,
    owner: Account,
    borrower: Account,
    moderator: Account,
    reason: str,
    deferred: bool,
) -> None:
    chat_id = (await create_chat(owner, borrower)).json()["id"]
    message_id = (await send_message(owner, chat_id, "sensitive evidence")).json()["id"]
    filed = await complain(borrower, "message", message_id, reason)
    assert filed.status_code == 201, filed.text
    await auth.db.execute(text(AUDIT_FAILURE))
    trigger = (
        """
        CREATE CONSTRAINT TRIGGER fixture_reject_audit_at_commit
        AFTER INSERT ON audit_record DEFERRABLE INITIALLY DEFERRED
        FOR EACH ROW EXECUTE FUNCTION fixture_reject_conversation_audit()
        """
        if deferred
        else """
        CREATE TRIGGER fixture_reject_audit_at_write
        BEFORE INSERT ON audit_record
        FOR EACH ROW EXECUTE FUNCTION fixture_reject_conversation_audit()
        """
    )
    await auth.db.execute(text(trigger))
    await auth.db.commit()
    response = await get(moderator, complaint_path(filed.json()))
    assert response.status_code == 500
    assert response.headers["content-type"].startswith("application/problem+json")
    assert "sensitive evidence" not in response.text
    assert not await records(auth)
