"""Assistant photos through private upload, message, history and cleanup."""

import asyncio
import json
from collections.abc import AsyncIterator
from datetime import timedelta
from io import BytesIO
from typing import Any
from uuid import UUID, uuid4

import pytest
from PIL import Image
from pydantic import SecretStr
from pydantic_ai.messages import ModelMessage
from pydantic_ai.models.function import AgentInfo, FunctionModel
from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.jobs import JobInfo
from campus.core.storage import Storage
from campus.modules.ai import assistant as assistant_routes
from campus.modules.ai import gateway
from campus.modules.ai.conversations import lock_assistant_owner
from campus.modules.files import ASSISTANT_PHOTO, File
from campus.modules.files.service import expire_photo, process_photo
from campus.modules.identity import User
from tests.test_ai_gateway import AI_CONSENT, CROSS_BORDER, consent, login
from tests.test_assistant import URL, configure, headers_for
from tests.test_identity import Auth
from tests.test_listings import auth, borrower, owner, places
from tests.test_photos import image
from tests.test_profile import Account

__all__ = ["auth", "borrower", "owner", "places"]

PHOTOS = "/api/v1/me/assistant/photos"
UPLOAD = "/api/v1/me/assistant/photo-uploads"


@pytest.fixture
def store(monkeypatch: pytest.MonkeyPatch) -> list[str]:
    deleted: list[str] = []
    monkeypatch.setattr(Storage, "delete", lambda _, key: deleted.append(key))
    for key, value in {
        "S3_ENDPOINT_URL": "http://storage.test",
        "S3_ACCESS_KEY": "test-key",
        "S3_SECRET_KEY": "test-secret",
    }.items():
        monkeypatch.setenv(f"CAMPUS_{key}", value)
    return deleted


def storage_config(auth: Auth) -> None:
    configure(
        auth,
        s3_endpoint_url="http://storage.test",
        s3_access_key=SecretStr("test-key"),
        s3_secret_key=SecretStr("test-secret"),
    )


async def upload(owner: Account, *, ready_file: bool = True) -> str:
    key = headers_for(owner.headers)
    response = await owner.auth.client.post(UPLOAD, headers=key)
    assert response.status_code == 201, response.text
    assert response.headers["cache-control"] == "private, no-store"
    form = response.json()
    assert form["fields"]["key"].endswith("/source")
    replay = await owner.auth.client.post(UPLOAD, headers=key)
    assert replay.status_code == 201
    assert replay.json() == form
    owner.auth.db.expire_all()
    file = await owner.auth.db.get(File, UUID(form["file_id"]))
    assert file
    assert file.purpose == ASSISTANT_PHOTO
    if ready_file:
        file.status = "ready"
        await owner.auth.db.commit()
    return str(form["file_id"])


async def photo_message(
    auth: Auth,
    headers: dict[str, str],
    ids: list[str],
    text: str = "",
    *,
    conversation_id: str | None = None,
) -> dict[str, Any]:
    reply = await auth.client.post(
        URL,
        headers=headers,
        json={"text": text, "photo_ids": ids},
        params={"conversation_id": conversation_id} if conversation_id else None,
    )
    assert reply.status_code == 200, reply.text
    frames = [
        json.loads(line[6:])
        for line in reply.text.splitlines()
        if line.startswith("data: ")
    ]
    assert frames[-1]["event"] == "done", frames
    return dict(frames[-1]["exchange"])


async def test_photo_only_replay_history_and_clear(
    owner: Account, store: list[str], monkeypatch: pytest.MonkeyPatch
) -> None:
    auth = owner.auth
    storage_config(auth)
    _, other = await login(auth, email="other-photo@university.example")

    def no_model(_: str) -> None:
        pytest.fail("Photo-only turns must not call an AI provider")

    monkeypatch.setattr(gateway, "infer_model", no_model)
    photo_id = await upload(owner)
    url = f"{PHOTOS}/{photo_id}"
    assert (await auth.client.get(url, headers=owner.headers)).status_code == 404
    key = headers_for(owner.headers)
    saved = await photo_message(auth, key, [photo_id])
    assert saved["photo_ids"] == [photo_id]
    assert saved["tokens"] == 0
    assert (await photo_message(auth, key, [photo_id]))["id"] == saved["id"]
    conflict = await auth.client.post(
        URL, headers=key, json={"text": "", "photo_ids": [str(uuid4())]}
    )
    assert conflict.status_code == 422
    history = await auth.client.get(URL, headers=owner.headers)
    assert [entry["photo_ids"] for entry in history.json()["items"]] == [[photo_id]]
    assert (await auth.client.get(url, headers=other)).status_code == 404
    assert (await auth.client.get(url)).status_code == 401
    owned = await auth.client.get(url, headers=owner.headers)
    assert owned.status_code == 200
    assert owned.headers["cache-control"] == "private, no-store"
    assert "/preview?" in owned.json()["preview_url"]

    assert (
        await auth.client.delete(URL, headers=headers_for(owner.headers))
    ).status_code == 204
    assert (await auth.client.get(url, headers=owner.headers)).status_code == 404
    auth.db.expire_all()
    file = await auth.db.get(File, UUID(photo_id))
    assert file
    assert file.status == "rejected"
    root = file.key
    file.expires_at = clock.now()
    await auth.db.commit()
    await expire_photo(
        auth.db, JobInfo(uuid4(), "files.expire", {"file_id": photo_id}, 1)
    )
    assert set(store) == {f"{root}/source", f"{root}/photo", f"{root}/preview"}


async def test_photo_validation_does_not_expose_ownership(owner: Account) -> None:
    auth = owner.auth
    storage_config(auth)
    _, other = await login(auth, email="other-photo@university.example")
    photo_id = await upload(owner)
    pending = await upload(owner, ready_file=False)
    for headers, ids, code in [
        (other, [photo_id], 404),
        (owner.headers, [pending], 404),
        (owner.headers, [photo_id, photo_id], 422),
        (owner.headers, [str(uuid4()) for _ in range(5)], 422),
    ]:
        reply = await auth.client.post(
            URL, headers=headers_for(headers), json={"text": "", "photo_ids": ids}
        )
        assert reply.status_code == code, reply.text


async def test_caption_only_is_sent_to_provider(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    auth = owner.auth
    storage_config(auth)
    headers = owner.headers
    await consent(auth, headers, CROSS_BORDER)
    await consent(auth, headers, AI_CONSENT)
    photo_id = await upload(owner)
    seen: list[list[ModelMessage]] = []

    async def caption(messages: list[ModelMessage], _: AgentInfo) -> AsyncIterator[str]:
        seen.append(messages)
        await asyncio.sleep(0)
        yield "I received your caption."

    monkeypatch.setattr(
        gateway, "infer_model", lambda _: FunctionModel(stream_function=caption)
    )
    saved = await photo_message(
        auth, headers_for(headers), [photo_id], "This is a caption"
    )
    assert saved["photo_ids"] == [photo_id]
    assert "This is a caption" in repr(seen[0])
    assert photo_id not in repr(seen[0])
    assert "storage.test" not in repr(seen[0])
    auth.db.expire_all()
    retained = await auth.db.get(File, UUID(photo_id))
    assert retained
    assert retained.expires_at > clock.now() + timedelta(days=2)


async def test_photo_message_reuses_standard_transcoding(
    owner: Account, store: list[str], monkeypatch: pytest.MonkeyPatch
) -> None:
    auth = owner.auth
    storage_config(auth)
    file_id = await upload(owner, ready_file=False)
    written: dict[str, bytes] = {}
    monkeypatch.setattr(Storage, "read", lambda _self, _key: image(exif=True))
    monkeypatch.setattr(
        Storage, "write", lambda _, key, data: written.__setitem__(key, data)
    )
    complete = await auth.client.post(
        f"/api/v1/files/{file_id}/complete", headers=headers_for(owner.headers)
    )
    assert complete.status_code == 202
    assert complete.json()["status"] == "processing"
    await process_photo(
        auth.db, JobInfo(uuid4(), "files.process", {"file_id": file_id}, 1)
    )
    await auth.db.commit()
    assert {key.rsplit("/", 1)[-1] for key in written} == {"photo", "preview"}
    for data in written.values():
        with Image.open(BytesIO(data)) as photo:
            assert not photo.getexif()
    status = await auth.client.get(f"/api/v1/files/{file_id}", headers=owner.headers)
    assert status.json()["status"] == "ready"
    assert not store
    exchange = await photo_message(auth, headers_for(owner.headers), [file_id])
    assert exchange["photo_ids"] == [file_id]


async def test_upload_staging_budget_is_isolated_and_atomic(
    owner: Account, borrower: Account
) -> None:
    auth = owner.auth
    storage_config(auth)
    auth.app.state.settings = auth.app.state.settings.model_copy(
        update={"assistant_photo_staged_limit": 1}
    )
    first, second = headers_for(owner.headers), headers_for(owner.headers)
    outcomes = await asyncio.gather(
        auth.client.post(UPLOAD, headers=first),
        auth.client.post(UPLOAD, headers=second),
    )
    assert sorted(response.status_code for response in outcomes) == [201, 429]
    index = next(
        index for index, result in enumerate(outcomes) if result.status_code == 201
    )
    original = outcomes[index].json()
    replay = await auth.client.post(UPLOAD, headers=[first, second][index])
    assert replay.status_code == 201
    assert replay.json()["file_id"] == original["file_id"]
    assert (
        await auth.client.post(UPLOAD, headers=headers_for(borrower.headers))
    ).status_code == 201

    file = await auth.db.get(File, UUID(original["file_id"]))
    assert file
    file.upload_expires_at = clock.now() - timedelta(seconds=1)
    file.status = "ready"
    await auth.db.commit()
    # A ready but unsent photo still uses a permit.
    assert (
        await auth.client.post(UPLOAD, headers=headers_for(owner.headers))
    ).status_code == 429
    await photo_message(auth, headers_for(owner.headers), [original["file_id"]])
    # Once a photo is saved and its source form is expired, this permit is free.
    assert (
        await auth.client.post(UPLOAD, headers=headers_for(owner.headers))
    ).status_code == 201


async def test_conversation_cleanup_preserves_photo_claims_in_other_pending_turns(
    owner: Account, store: list[str], monkeypatch: pytest.MonkeyPatch
) -> None:
    auth = owner.auth
    storage_config(auth)
    await consent(auth, owner.headers, CROSS_BORDER)
    await consent(auth, owner.headers, AI_CONSENT)
    initial = await upload(owner)
    unique = await upload(owner)
    await photo_message(auth, headers_for(owner.headers), [initial, unique])
    new = await auth.client.post(
        "/api/v1/me/assistant/conversations", headers=headers_for(owner.headers)
    )
    assert new.status_code == 201, new.text
    other = new.json()["id"]
    started, release = asyncio.Event(), asyncio.Event()

    async def stream(_: list[ModelMessage], _info: AgentInfo) -> AsyncIterator[str]:
        started.set()
        await release.wait()
        yield "Saved response."

    monkeypatch.setattr(
        gateway, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    pending = asyncio.create_task(
        auth.client.post(
            URL,
            params={"conversation_id": other},
            headers=headers_for(owner.headers),
            json={"text": "Read the caption", "photo_ids": [initial]},
        )
    )
    try:
        await asyncio.wait_for(started.wait(), timeout=90)
        response = await auth.client.delete(URL, headers=headers_for(owner.headers))
        assert response.status_code == 204, response.text
        for file_id in (initial, unique):
            assert (
                await auth.client.get(f"{PHOTOS}/{file_id}", headers=owner.headers)
            ).status_code == 404
        for file_id, status in [(initial, "ready"), (unique, "rejected")]:
            file = await auth.db.get(File, UUID(file_id), populate_existing=True)
            assert file is not None
            assert file.status == status
    finally:
        release.set()
        result = await asyncio.wait_for(pending, timeout=90)
    assert result.status_code == 200
    assert "event: done" in result.text
    assert (
        await auth.client.get(f"{PHOTOS}/{initial}", headers=owner.headers)
    ).status_code == 200

    deleted = await auth.client.delete(
        f"/api/v1/me/assistant/conversations/{other}",
        headers=headers_for(owner.headers),
    )
    assert deleted.status_code == 204, deleted.text
    assert (
        await auth.client.get(f"{PHOTOS}/{initial}", headers=owner.headers)
    ).status_code == 404
    assert not store  # Storage retirement is deferred until the signed upload expires.


async def test_deleting_conversation_stops_late_photo_reply_and_retires_file(
    owner: Account, store: list[str], monkeypatch: pytest.MonkeyPatch
) -> None:
    auth = owner.auth
    storage_config(auth)
    await consent(auth, owner.headers, CROSS_BORDER)
    await consent(auth, owner.headers, AI_CONSENT)
    photo_id = await upload(owner)
    new = await auth.client.post(
        "/api/v1/me/assistant/conversations", headers=headers_for(owner.headers)
    )
    assert new.status_code == 201, new.text
    conversation = new.json()["id"]
    started, release = asyncio.Event(), asyncio.Event()

    async def stream(_: list[ModelMessage], _info: AgentInfo) -> AsyncIterator[str]:
        started.set()
        await release.wait()
        yield "This answer must not resurrect the deleted conversation."

    monkeypatch.setattr(
        gateway, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    pending = asyncio.create_task(
        auth.client.post(
            URL,
            params={"conversation_id": conversation},
            headers=headers_for(owner.headers),
            json={"text": "Read the caption", "photo_ids": [photo_id]},
        )
    )
    try:
        await asyncio.wait_for(started.wait(), timeout=90)
        deleted = await auth.client.delete(
            f"/api/v1/me/assistant/conversations/{conversation}",
            headers=headers_for(owner.headers),
        )
        assert deleted.status_code == 204, deleted.text
    finally:
        release.set()
        result = await asyncio.wait_for(pending, timeout=90)
    assert result.status_code == 200
    assert "event: error" in result.text
    assert "assistant-cleared" in result.text
    assert "event: done" not in result.text
    assert (
        await auth.client.get(f"{PHOTOS}/{photo_id}", headers=owner.headers)
    ).status_code == 404
    file = await auth.db.get(File, UUID(photo_id), populate_existing=True)
    assert file is not None
    assert file.status == "rejected"
    assert not store


async def test_authenticated_upload_waiting_at_owner_lock_cannot_outlive_erasure(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    auth = owner.auth
    storage_config(auth)
    reached: asyncio.Future[UUID] = asyncio.get_running_loop().create_future()
    resume = asyncio.Event()

    async def pause_after_authorization(session: AsyncSession, user_id: UUID) -> None:
        reached.set_result(user_id)
        await resume.wait()
        await lock_assistant_owner(session, user_id)

    monkeypatch.setattr(
        assistant_routes, "lock_assistant_owner", pause_after_authorization
    )
    monkeypatch.setattr(
        Storage,
        "upload",
        lambda *_: pytest.fail("An erased owner must not sign a form"),
    )
    request = asyncio.create_task(
        auth.client.post(UPLOAD, headers=headers_for(owner.headers))
    )
    try:
        user_id = await asyncio.wait_for(reached, timeout=10)
        async with auth.app.state.session_factory.begin() as session:
            await lock_assistant_owner(session, user_id)
            await session.execute(
                update(User).where(User.id == user_id).values(anonymized_at=clock.now())
            )
            resume.set()
        assert (await asyncio.wait_for(request, timeout=10)).status_code == 404
        async with auth.app.state.session_factory.begin() as session:
            assert (
                await session.scalar(
                    select(File.id).where(
                        File.owner_id == user_id, File.purpose == ASSISTANT_PHOTO
                    )
                )
                is None
            )
    finally:
        resume.set()
        if not request.done():
            request.cancel()
            await asyncio.gather(request, return_exceptions=True)
