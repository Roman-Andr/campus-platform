"""Slow document I/O does not hold the API pool or bypass a revocation."""

import asyncio
from collections.abc import AsyncIterator
from threading import Event
from uuid import uuid4

import pytest
from sqlalchemy.ext.asyncio import AsyncEngine
from sqlalchemy.pool import AsyncAdaptedQueuePool

from campus.core.storage import Storage
from tests.test_chat import ROOT, account, create_chat
from tests.test_chat_document_delivery import (
    chat_auth,
    fake_objects,
    keyed,
    send,
    stage,
)
from tests.test_identity import Auth

__all__ = ["chat_auth", "fake_objects"]

_WAIT_SECONDS = 20


def api_pool(auth: Auth) -> AsyncAdaptedQueuePool:
    engine = auth.app.state.session_factory.kw["bind"]
    assert isinstance(engine, AsyncEngine)
    assert isinstance(engine.pool, AsyncAdaptedQueuePool)
    return engine.pool


async def test_slow_download_releases_api_lease_and_rechecks_signout(
    chat_auth: Auth, fake_objects: dict[str, bytes], monkeypatch: pytest.MonkeyPatch
) -> None:
    sender = await account(chat_auth, "sender@university.example")
    recipient = await account(chat_auth, "reader@university.example")
    room = (await create_chat(sender, recipient)).json()["id"]
    root = f"{ROOT}/{room}"
    document = await stage(sender, root, "notes.txt", b"private-file-fixture")
    data = {"client_id": str(uuid4()), "text": "", "document_ids": [document]}
    message = (await send(sender, root, data)).json()["id"]
    path = f"{root}/messages/{message}/documents/{document}"

    loop = asyncio.get_running_loop()
    reading = asyncio.Event()
    finish = Event()

    def delayed_read(_storage: Storage, key: str, _etag: str, _cap: int) -> bytes:
        loop.call_soon_threadsafe(reading.set)
        assert finish.wait(_WAIT_SECONDS)
        return fake_objects[key]

    monkeypatch.setattr(Storage, "read_version", delayed_read)
    api = chat_auth.client
    download = asyncio.create_task(api.get(path, headers=recipient.headers))
    try:
        await asyncio.wait_for(reading.wait(), _WAIT_SECONDS)
        assert api_pool(chat_auth).checkedout() == 0
        revoked = await api.post("/api/v1/auth/sign-out", headers=keyed(recipient))
        assert revoked.status_code == 204, revoked.text
    finally:
        finish.set()
        result = await download
    assert result.status_code == 401, result.text
    assert b"private-file-fixture" not in result.content


async def test_slow_upload_releases_api_lease_and_rechecks_signout(
    chat_auth: Auth, fake_objects: dict[str, bytes]
) -> None:
    sender = await account(chat_auth, "sender@university.example")
    recipient = await account(chat_auth, "reader@university.example")
    room = (await create_chat(sender, recipient)).json()["id"]
    uploads = f"{ROOT}/{room}/document-uploads"
    api = chat_auth.client
    reserved = await api.post(
        uploads,
        headers=keyed(sender),
        json={"name": "notes.txt", "media_type": "text/plain", "size_bytes": 6},
    )
    assert reserved.status_code == 201, reserved.text
    begin = asyncio.Event()
    finish = asyncio.Event()

    async def slow_body() -> AsyncIterator[bytes]:
        begin.set()
        await finish.wait()
        yield b"campus"

    upload = asyncio.create_task(
        api.put(
            f"{uploads}/{reserved.json()['id']}/content",
            headers={**sender.headers, "Content-Type": "text/plain"},
            content=slow_body(),
        )
    )
    try:
        await asyncio.wait_for(begin.wait(), _WAIT_SECONDS)
        assert api_pool(chat_auth).checkedout() == 0
        revoked = await api.post("/api/v1/auth/sign-out", headers=keyed(sender))
        assert revoked.status_code == 204, revoked.text
    finally:
        finish.set()
        result = await upload
    assert result.status_code == 401, result.text
    assert fake_objects == {}
