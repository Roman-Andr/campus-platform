"""Authorized raw staging, with the private object store replaced locally."""

from uuid import uuid4

import pytest
from pydantic import SecretStr
from sqlalchemy import func, select

from campus.core.outbox import OutboxMessage
from campus.core.storage import Storage
from tests.test_chat import ROOT, account, chat_auth, create_chat
from tests.test_chat_document_delivery import keyed
from tests.test_identity import Auth
from tests.test_profile import Account

__all__ = ["chat_auth"]


async def check_required_keys(alice: Account, content: str, item: str) -> None:
    api = alice.auth.client
    for method, path in (("PUT", content), ("DELETE", item)):
        missing = await api.request(method, path, headers=alice.headers)
        assert missing.status_code == 400
        assert missing.json()["code"] == "idempotency_key_missing"
        bad_key = await api.request(
            method, path, headers={**alice.headers, "Idempotency-Key": "not-a-uuid"}
        )
        assert bad_key.status_code == 400
        assert bad_key.json()["code"] == "idempotency_key_invalid"


async def test_chat_documents_are_staged_once_and_never_exposed_as_photos(
    chat_auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    alice = await account(chat_auth, "alice@university.example")
    bob = await account(chat_auth, "bob@university.example")
    room = (await create_chat(alice, bob)).json()["id"]
    uploads = f"{ROOT}/{room}/document-uploads"
    headers = {**alice.headers, "Idempotency-Key": str(uuid4())}
    data = {"name": "fixture.txt", "media_type": "text/plain", "size_bytes": 5}
    api = chat_auth.client
    chat_auth.app.state.settings = chat_auth.settings.model_copy(
        update={
            "s3_endpoint_url": "http://storage.test",
            "s3_access_key": SecretStr("fixture"),
            "s3_secret_key": SecretStr("fixture"),
        }
    )
    objects: list[tuple[str, bytes, str]] = []

    def write(_storage: Storage, key: str, body: bytes, media_type: str) -> None:
        assert key.startswith("documents/")
        objects.append((key, body, media_type))

    monkeypatch.setattr(Storage, "write_private_document", write)

    reserved = await api.post(uploads, headers=headers, json=data)
    assert reserved.status_code == 201, reserved.text
    receipt = reserved.json()
    assert receipt["state"] == "pending"
    assert "url" not in receipt
    assert (await api.post(uploads, headers=headers, json=data)).json() == receipt
    bad = await api.post(uploads, headers=headers, json={**data, "name": "other.txt"})
    assert bad.status_code == 409
    item = f"{uploads}/{receipt['id']}"
    content = f"{item}/content"
    await check_required_keys(alice, content, item)
    assert (
        await api.put(
            content,
            headers={**keyed(bob), "Content-Type": "text/plain"},
            content=b"hello",
        )
    ).status_code == 404
    actor = {**keyed(alice), "Content-Type": "text/plain"}
    assert (await api.put(content, headers=actor, content=b"x")).status_code == 422
    first = await api.put(content, headers=actor, content=b"hello")
    assert first.status_code == 200, first.text
    assert first.json()["state"] == "ready"
    assert (
        await api.put(content, headers=actor, content=b"hello")
    ).json() == first.json()
    assert (await api.put(content, headers=actor, content=b"other")).status_code == 409
    other_key = {**keyed(alice), "Content-Type": "text/plain"}
    assert (
        await api.put(content, headers=other_key, content=b"hello")
    ).json() == first.json()
    assert len(objects) == 1
    assert objects[0][1:] == (b"hello", "text/plain")

    legacy = await api.get(f"/api/v1/files/{receipt['id']}", headers=alice.headers)
    assert legacy.status_code == 404
    assert (await api.delete(item, headers=keyed(bob))).status_code == 404
    cancellation = keyed(alice)
    assert (await api.delete(item, headers=cancellation)).status_code == 204
    assert (await api.delete(item, headers=cancellation)).status_code == 204
    assert (await api.put(content, headers=actor, content=b"hello")).status_code == 409
    assert (await api.post(uploads, headers=headers, json=data)).status_code == 409
    assert len(objects) == 1
    assert (
        await chat_auth.db.scalar(
            select(func.count())
            .select_from(OutboxMessage)
            .where(OutboxMessage.topic == "files.cancel_chat_document")
        )
        == 1
    )
