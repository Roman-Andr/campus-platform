"""Private ordinary document delivery through real chat routes and archive."""

from datetime import timedelta
from typing import Any
from uuid import uuid4

import httpx2
import pytest
from pydantic import SecretStr
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncEngine

from campus.core.db import create_session_factory
from campus.core.jobs import JobInfo
from campus.core.outbox import OutboxMessage
from campus.core.storage import Storage
from campus.modules.chat.retention import archive_messages
from campus.modules.files.service import cancel_chat_document_object
from tests.test_chat import ROOT, account, chat_auth, create_chat, history
from tests.test_chat_retention import add_chat_file
from tests.test_identity import Auth
from tests.test_profile import Account

__all__ = ["chat_auth"]


def keyed(actor: Account) -> dict[str, str]:
    return {**actor.headers, "Idempotency-Key": str(uuid4())}


async def stage(actor: Account, root: str, name: str, payload: bytes) -> str:
    uploads = f"{root}/document-uploads"
    api = actor.auth.client
    reserved = await api.post(
        uploads,
        headers=keyed(actor),
        json={"name": name, "media_type": "text/plain", "size_bytes": len(payload)},
    )
    assert reserved.status_code == 201, reserved.text
    document_id: str = reserved.json()["id"]
    result = await api.put(
        f"{uploads}/{document_id}/content",
        headers={**actor.headers, "Content-Type": "text/plain"},
        content=payload,
    )
    assert result.status_code == 200, result.text
    return document_id


@pytest.fixture
def fake_objects(chat_auth: Auth, monkeypatch: pytest.MonkeyPatch) -> dict[str, bytes]:
    chat_auth.app.state.settings = chat_auth.settings.model_copy(
        update={
            "s3_endpoint_url": "http://storage.test",
            "s3_access_key": SecretStr("fixture"),
            "s3_secret_key": SecretStr("fixture"),
        }
    )
    objects: dict[str, bytes] = {}

    def write(_storage: Storage, key: str, data: bytes, _media_type: str) -> None:
        objects[key] = data

    def metadata(_storage: Storage, key: str) -> tuple[int, str]:
        return len(objects[key]), "fixed-etag"

    def read(_storage: Storage, key: str, etag: str, max_bytes: int) -> bytes:
        assert etag == "fixed-etag"
        assert len(objects[key]) <= max_bytes
        return objects[key]

    monkeypatch.setattr(Storage, "write_private_document", write)
    monkeypatch.setattr(Storage, "object_metadata", metadata)
    monkeypatch.setattr(Storage, "read_version", read)
    return objects


async def send(
    account_: Account,
    root: str,
    data: dict[str, Any],
    *,
    headers: dict[str, str] | None = None,
) -> httpx2.Response:
    return await account_.auth.client.post(
        f"{root}/messages", json=data, headers=headers or keyed(account_)
    )


async def test_mixed_send_is_ordered_and_bound_to_sender_chat(
    chat_auth: Auth, fake_objects: dict[str, bytes]
) -> None:
    alice = await account(chat_auth, "alice@university.example")
    bob = await account(chat_auth, "bob@university.example")
    room = (await create_chat(alice, bob)).json()["id"]
    root = f"{ROOT}/{room}"
    own = await stage(alice, root, "notes.txt", b"Alice")
    foreign = await stage(bob, root, "private.txt", b"Bob")
    second = await stage(alice, root, "schedule.txt", b"Campus")
    photo = await add_chat_file(chat_auth, room, alice.tokens["user"]["id"])
    data = {
        "client_id": str(uuid4()),
        "text": "",
        "document_ids": [second, own],
        "photo_ids": [str(photo.id)],
    }
    invalid = await send(alice, root, {**data, "document_ids": [own, foreign]})
    assert invalid.status_code == 409, invalid.text
    assert (await send(alice, root, {**data, "photo_ids": [own]})).status_code == 409

    key = keyed(alice)
    created = await send(alice, root, data, headers=key)
    assert created.status_code == 201, created.text
    saved = created.json()
    assert saved["text"] == ""
    assert saved["photo_ids"] == [str(photo.id)]
    assert saved["documents"] == [
        {
            "id": second,
            "name": "schedule.txt",
            "media_type": "text/plain",
            "size_bytes": 6,
        },
        {"id": own, "name": "notes.txt", "media_type": "text/plain", "size_bytes": 5},
    ]
    assert (await send(alice, root, data, headers=key)).json() == saved
    retry = await send(alice, root, data)
    assert retry.status_code == 200, retry.text
    assert retry.json() == saved
    assert (
        await send(alice, root, {**data, "document_ids": [own, second]})
    ).status_code == 409
    assert (
        await send(alice, root, {**data, "client_id": str(uuid4())})
    ).status_code == 422  # Preserve the ordinary invalid-photo status.
    assert (
        await send(alice, root, {**data, "client_id": str(uuid4()), "photo_ids": []})
    ).status_code == 409
    assert (await history(bob, room)).json()["items"][0]["documents"] == saved[
        "documents"
    ]
    assert len(fake_objects) == 3
    await check_edit_replay_after_loss(alice, root, saved["id"], delete=False, peer=bob)


async def test_download_rechecks_membership_and_archive_then_revokes_on_delete(
    chat_auth: Auth,
    fake_objects: dict[str, bytes],
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    alice = await account(chat_auth, "alice@university.example")
    bob = await account(chat_auth, "bob@university.example")
    outsider = await account(chat_auth, "other@university.example")
    room = (await create_chat(alice, bob)).json()["id"]
    root = f"{ROOT}/{room}"
    document = await stage(alice, root, "Заметка.txt", b"notes")
    key = keyed(alice)
    data = {"client_id": str(uuid4()), "text": "", "document_ids": [document]}
    created = await send(alice, root, data, headers=key)
    assert created.status_code == 201, created.text
    message = f"{root}/messages/{created.json()['id']}"
    url = f"{message}/documents/{document}"
    api = chat_auth.client

    with monkeypatch.context() as no_object_store:

        def fail(_storage: Storage, _key: str) -> tuple[int, str]:
            pytest.fail("HEAD must not access the object store")

        no_object_store.setattr(Storage, "object_metadata", fail)
        response = await api.head(url, headers=bob.headers)
        assert response.status_code == 200, response.text
        assert response.content == b""
        assert response.headers["content-length"] == "5"
        assert (await api.head(url, headers=outsider.headers)).status_code == 404

    get = await api.get(url, headers=bob.headers)
    assert get.status_code == 200
    assert get.content == b"notes"
    assert get.headers["cache-control"] == "private, no-store"
    assert get.headers["x-content-type-options"] == "nosniff"
    assert "filename*=UTF-8''%D0" in get.headers["content-disposition"]
    assert "location" not in get.headers
    [object_key] = fake_objects.keys()
    fake_objects[object_key] = b"wrong"
    corrupt = await api.get(url, headers=bob.headers)
    assert corrupt.status_code == 502
    assert b"wrong" not in corrupt.content
    fake_objects[object_key] = b"notes"
    assert (await api.get(f"{message}/photos", headers=bob.headers)).json()[
        "items"
    ] == []

    assert isinstance(chat_auth.db.bind, AsyncEngine)
    report = await archive_messages(
        create_session_factory(chat_auth.db.bind),
        chat_auth.settings.model_copy(
            update={"chat_message_archive_after": timedelta(0)}
        ),
    )
    assert report["archived"] == 1
    assert report["failed"] == 0
    assert (await api.get(url, headers=bob.headers)).content == b"notes"
    assert (
        await api.delete(f"{root}/membership", headers=keyed(bob))
    ).status_code == 204
    assert (await api.get(url, headers=bob.headers)).status_code == 404
    await check_edit_replay_after_loss(alice, root, created.json()["id"], delete=True)
    assert (await api.head(url, headers=alice.headers)).status_code == 404
    assert (await send(alice, root, data, headers=key)).status_code == 404
    await verify_deleted_object_cleanup(
        chat_auth, fake_objects, monkeypatch, object_key
    )


async def check_edit_replay_after_loss(
    sender: Account,
    root: str,
    message_id: str,
    *,
    delete: bool,
    peer: Account | None = None,
) -> None:
    api = sender.auth.client
    path = f"{root}/messages/{message_id}"
    patch = {"text": "Edited caption"}
    key = keyed(sender)
    response = await api.patch(path, headers=key, json=patch)
    assert response.status_code == 200, response.text
    [*_, document] = response.json()["documents"]
    assert (await api.patch(path, headers=key, json=patch)).json() == response.json()

    create_key = str(uuid4())
    if peer is not None:
        chat = await create_chat(sender, peer, key=create_key)
        assert chat.status_code == 200, chat.text
        assert chat.json()["last_message"]["documents"]
        assert (await create_chat(sender, peer, key=create_key)).json() == chat.json()

    remove = path if delete else f"{root}/membership"
    assert (await api.delete(remove, headers=keyed(sender))).status_code == 204
    result = await api.patch(path, headers=key, json=patch)
    assert result.status_code == 404, result.text
    assert "documents" not in result.json()
    assert document["id"] not in result.text
    if peer is not None:
        again = await create_chat(sender, peer, key=create_key)
        assert again.status_code == 404
        assert document["id"] not in again.text


async def verify_deleted_object_cleanup(
    chat_auth: Auth,
    fake_objects: dict[str, bytes],
    monkeypatch: pytest.MonkeyPatch,
    object_key: str,
) -> None:
    assert fake_objects == {object_key: b"notes"}  # Only worker touches object storage.
    job = await chat_auth.db.scalar(
        select(OutboxMessage).where(OutboxMessage.topic == "files.cancel_chat_document")
    )
    assert job is not None

    deleted: list[str] = []

    def remove(_storage: Storage, requested: str) -> None:
        assert requested == object_key
        deleted.append(requested)
        fake_objects.pop(requested, None)

    monkeypatch.setattr(Storage, "delete", remove)
    monkeypatch.setattr(
        "campus.modules.files.service.get_settings",
        lambda: chat_auth.app.state.settings,
    )
    await cancel_chat_document_object(
        chat_auth.db, JobInfo(job.id, job.topic, job.payload, 1)
    )
    await chat_auth.db.commit()
    await cancel_chat_document_object(
        chat_auth.db, JobInfo(job.id, job.topic, job.payload, 2)
    )
    assert fake_objects == {}
    assert deleted == [object_key]
