"""One real ordinary chat HTTP route flow with synthetic PCM and fake storage."""

import asyncio
from collections.abc import Callable
from typing import Any
from uuid import uuid4

import pytest
from pydantic import SecretStr
from starlette.types import Message

from campus.core.storage import Storage, storage_io
from campus.modules.chat import voice_api
from campus.modules.chat.voice_pcm import VoicePcm
from campus.modules.chat.voice_playback import VerifiedVoicePlayback
from tests.test_chat import ROOT, account, chat_auth, create_chat
from tests.test_identity import Auth
from tests.test_profile import Account

__all__ = ["chat_auth"]

_PCM = b"\x00\x00\x01\x00"


def _key(actor: Account, key: str | None = None) -> dict[str, str]:
    return {**actor.headers, "Idempotency-Key": key or str(uuid4())}


@pytest.fixture
def voice_objects(chat_auth: Auth, monkeypatch: pytest.MonkeyPatch) -> dict[str, bytes]:
    chat_auth.app.state.settings = chat_auth.settings.model_copy(
        update={
            "s3_endpoint_url": "http://voice-fixture.invalid",
            "s3_access_key": SecretStr("fixture"),
            "s3_secret_key": SecretStr("fixture"),
        }
    )
    rows: dict[str, bytes] = {}

    def write(_storage: Storage, key: str, body: bytes) -> None:
        rows[key] = body

    def metadata(_storage: Storage, key: str) -> tuple[int, str]:
        return len(rows[key]), "sealed-test-version"

    def read(_storage: Storage, key: str, etag: str, max_bytes: int) -> bytes:
        assert etag == "sealed-test-version"
        assert len(rows[key]) <= max_bytes
        return rows[key]

    monkeypatch.setattr(Storage, "write_chat_voice", write)
    monkeypatch.setattr(Storage, "object_metadata", metadata)
    monkeypatch.setattr(Storage, "read_version", read)
    return rows


async def _visible_voice(actor: Account, room: str) -> tuple[str, str]:
    client = actor.auth.client
    reserved = await client.post(
        f"{room}/voice-uploads", headers=_key(actor), json={"size_bytes": len(_PCM)}
    )
    assert reserved.status_code == 201, reserved.text
    voice_id: str = reserved.json()["id"]
    put = await client.put(
        f"{room}/voice-uploads/{voice_id}/content",
        content=_PCM,
        headers={**_key(actor), "Content-Type": "application/octet-stream"},
    )
    assert put.status_code == 200, put.text
    sent = await client.post(
        f"{room}/messages",
        headers=_key(actor),
        json={"client_id": str(uuid4()), "text": "", "voice_id": voice_id},
    )
    assert sent.status_code == 201, sent.text
    message_id: str = sent.json()["id"]
    return message_id, voice_id


async def test_voice_reserve_put_send_dedup_and_read(  # noqa: PLR0915 - one HTTP lifecycle
    chat_auth: Auth, voice_objects: dict[str, bytes]
) -> None:
    alice = await account(chat_auth, "voice-http-alice@university.example")
    bob = await account(chat_auth, "voice-http-bob@university.example")
    outside = await account(chat_auth, "voice-http-outside@university.example")
    chat_id = (await create_chat(alice, bob)).json()["id"]
    room = f"{ROOT}/{chat_id}"
    client = chat_auth.client
    reserves = f"{room}/voice-uploads"
    reserve_header = _key(alice)

    odd = await client.post(reserves, headers=_key(alice), json={"size_bytes": 3})
    assert odd.status_code == 422, odd.text
    created = await client.post(
        reserves, headers=reserve_header, json={"size_bytes": len(_PCM)}
    )
    assert created.status_code == 201, created.text
    assert set(created.json()) == {"id", "size_bytes", "state", "expires_at"}
    again = await client.post(
        reserves, headers=reserve_header, json={"size_bytes": len(_PCM)}
    )
    assert again.status_code == 201, again.text
    assert again.json() == created.json()
    assert "Idempotent-Replayed" not in again.headers
    clashing = await client.post(
        reserves, headers=reserve_header, json={"size_bytes": len(_PCM) + 2}
    )
    assert clashing.status_code == 409, clashing.text

    voice_id = created.json()["id"]
    content = f"{reserves}/{voice_id}/content"
    live = {**_key(alice), "Content-Type": "application/octet-stream"}
    foreign = await client.put(content, content=_PCM, headers={**live, **bob.headers})
    assert foreign.status_code == 404, foreign.text
    wrong_type = await client.put(
        content, content=_PCM, headers={**live, "Content-Type": "audio/wav"}
    )
    assert wrong_type.status_code == 415
    short = await client.put(content, content=_PCM[:-1], headers=live)
    assert short.status_code == 422, short.text
    assert not voice_objects
    uploaded = await client.put(content, content=_PCM, headers=live)
    assert uploaded.status_code == 200, uploaded.text
    assert uploaded.json()["state"] == "ready"
    repeated = await client.put(content, content=_PCM, headers=live)
    assert repeated.status_code == 200, repeated.text
    assert repeated.json() == uploaded.json()
    assert "Idempotent-Replayed" not in repeated.headers
    changed = await client.put(content, content=bytes(len(_PCM)), headers=live)
    assert changed.status_code == 409, changed.text
    assert list(voice_objects.values()) == [_PCM]

    draft = {"client_id": str(uuid4()), "text": "", "voice_id": voice_id}
    mixed = await client.post(
        f"{room}/messages",
        headers=_key(alice),
        json={**draft, "text": "not voice only"},
    )
    assert mixed.status_code == 422, mixed.text
    send_key = _key(alice)
    sent = await client.post(f"{room}/messages", headers=send_key, json=draft)
    assert sent.status_code == 201, sent.text
    message = sent.json()
    assert message["text"] == "🎙"
    assert message["voice"] == {"id": voice_id, "frame_count": 2}
    assert "has_voice" not in message
    assert "raw.pcm" not in sent.text
    natural = await client.post(f"{room}/messages", headers=_key(alice), json=draft)
    assert natural.status_code == 200, natural.text
    assert natural.json()["id"] == message["id"]
    history = await client.get(f"{room}/messages", headers=bob.headers)
    assert [item["id"] for item in history.json()["items"]] == [message["id"]]
    edited = await client.patch(
        f"{room}/messages/{message['id']}",
        headers=_key(alice),
        json={"text": "not editable as text"},
    )
    assert edited.status_code == 422, edited.text

    audio = f"{room}/messages/{message['id']}/voice/{voice_id}/content"
    anonymous = await client.get(audio, headers=outside.headers)
    assert anonymous.status_code == 404
    assert anonymous.headers["content-type"].startswith("application/problem+json")
    head = await client.head(audio, headers=bob.headers)
    assert head.status_code == 200, head.text
    assert head.content == b""
    audio_response = await client.get(
        audio, headers={**bob.headers, "Range": "bytes=0-1"}
    )
    assert audio_response.status_code == 200, audio_response.text
    pcm = VoicePcm(len(_PCM))
    assert audio_response.headers["content-type"] == "audio/wav"
    assert audio_response.headers["cache-control"] == "private, no-store, no-transform"
    assert int(head.headers["content-length"]) == pcm.wav_byte_length
    assert audio_response.content == pcm.wav_header() + _PCM

    storage_key = next(iter(voice_objects))
    voice_objects[storage_key] = b"\x01" * len(_PCM)
    corrupted = await client.get(audio, headers=bob.headers)
    assert corrupted.status_code == 502, corrupted.text
    assert corrupted.headers["content-type"].startswith("application/problem+json")
    voice_objects[storage_key] = _PCM

    removed = await client.delete(
        f"{room}/messages/{message['id']}", headers=_key(alice)
    )
    assert removed.status_code == 204, removed.text
    hidden = await client.get(audio, headers=bob.headers)
    assert hidden.status_code == 404
    replay = await client.post(f"{room}/messages", headers=send_key, json=draft)
    assert replay.status_code == 404, replay.text
    assert voice_id not in replay.text


async def test_leave_during_storage_read_never_releases_audio(
    chat_auth: Auth, voice_objects: dict[str, bytes], monkeypatch: pytest.MonkeyPatch
) -> None:
    alice = await account(chat_auth, "voice-leave-alice@university.example")
    bob = await account(chat_auth, "voice-leave-bob@university.example")
    chat_id = (await create_chat(alice, bob)).json()["id"]
    room = f"{ROOT}/{chat_id}"
    message_id, voice_id = await _visible_voice(alice, room)
    entered = asyncio.Event()
    resume = asyncio.Event()
    original = storage_io

    async def pause_read[T](operation: Callable[..., T], *args: Any) -> T:
        if getattr(operation, "__func__", None) is Storage.read_version:
            entered.set()
            await resume.wait()
        return await original(operation, *args)

    monkeypatch.setattr(voice_api, "storage_io", pause_read)
    client = chat_auth.client
    audio = f"{room}/messages/{message_id}/voice/{voice_id}/content"
    async with asyncio.TaskGroup() as tasks:
        downloading = tasks.create_task(client.get(audio, headers=bob.headers))
        try:
            await asyncio.wait_for(entered.wait(), 5)
            left = await client.delete(f"{room}/membership", headers=_key(bob))
            assert left.status_code == 204, left.text
        finally:
            resume.set()
    denied = downloading.result()
    assert denied.status_code == 404, denied.text
    assert denied.headers["content-type"].startswith("application/problem+json")
    assert list(voice_objects.values()) == [_PCM]


async def test_voice_response_deadline_releases_admission_lease(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(voice_api, "_RESPONSE_TIMEOUT", 0.05)
    leases = [voice_api._VoiceLease() for _ in range(3)]
    pcm = VoicePcm(len(_PCM))
    response = voice_api._VoiceResponse(
        VerifiedVoicePlayback(pcm.wav_header(), _PCM), leases[0]
    )
    sent: list[str] = []
    blocked = asyncio.Event()

    async def send(message: Message) -> None:
        if message["type"] == "http.response.body":
            await blocked.wait()
        sent.append(message["type"])

    async def receive() -> Message:
        raise AssertionError("Modern streaming transport does not poll receive")

    try:
        with pytest.raises(TimeoutError):
            await response(
                {"type": "http", "asgi": {"spec_version": "2.4"}}, receive, send
            )
        assert sent == ["http.response.start"]
        leases.append(voice_api._VoiceLease())
    finally:
        for lease in leases:
            lease.release()
