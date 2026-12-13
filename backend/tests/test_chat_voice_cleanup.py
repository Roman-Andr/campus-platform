"""Voice cleanup uses private raw objects, not the photo pipeline."""

from typing import cast
from unittest.mock import AsyncMock, Mock
from uuid import uuid4

import pytest
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Settings
from campus.core.jobs import JobInfo
from campus.core.storage import Storage
from campus.core.web import ProblemError
from campus.modules.chat import retention, voice_reservations
from campus.modules.files import CHAT_DOCUMENT, CHAT_VOICE, File
from campus.modules.files import service as files


def _file(purpose: str, *, linked: bool = False, status: str = "rejected") -> File:
    ident = uuid4()
    return File(
        id=ident,
        key=f"chat-voice/{ident}/raw.pcm" if purpose == CHAT_VOICE else str(ident),
        purpose=purpose,
        status=status,
        message_id=uuid4() if linked else None,
        expires_at=clock.now(),
    )


def _fake_storage(monkeypatch: pytest.MonkeyPatch, file: File) -> Mock:
    storage = Mock(spec=Storage)
    monkeypatch.setattr(files, "Storage", lambda _: storage)
    monkeypatch.setattr(files, "get_settings", object)
    monkeypatch.setattr(files, "locked_file", AsyncMock(return_value=file))
    return storage


def _job(file: File) -> JobInfo:
    return cast("JobInfo", Mock(payload={"file_id": str(file.id)}))


@pytest.mark.asyncio
@pytest.mark.parametrize("linked", [False, True])
async def test_voice_cancel_removes_raw_bytes_keeps_only_draft_tombstone(
    monkeypatch: pytest.MonkeyPatch, *, linked: bool
) -> None:
    file = _file(CHAT_VOICE, linked=linked)
    storage = _fake_storage(monkeypatch, file)
    session = AsyncMock(spec=AsyncSession)
    await files.cancel_chat_voice_object(session, _job(file))
    storage.delete.assert_called_once_with(file.key)
    if linked:
        session.delete.assert_awaited_once_with(file)
    else:
        session.delete.assert_not_awaited()


@pytest.mark.asyncio
@pytest.mark.parametrize(
    ("purpose", "status"), [(CHAT_DOCUMENT, "rejected"), (CHAT_VOICE, "ready")]
)
async def test_voice_cancel_worker_does_not_touch_docs_or_ready_voice(
    monkeypatch: pytest.MonkeyPatch, purpose: str, status: str
) -> None:
    file = _file(purpose, status=status)
    storage = _fake_storage(monkeypatch, file)
    session = AsyncMock(spec=AsyncSession)
    await files.cancel_chat_voice_object(session, _job(file))
    storage.delete.assert_not_called()
    session.delete.assert_not_awaited()


@pytest.mark.asyncio
@pytest.mark.parametrize("linked", [False, True])
async def test_voice_expiry_preserves_linked_voice_and_cleans_raw_draft(
    monkeypatch: pytest.MonkeyPatch, *, linked: bool
) -> None:
    file = _file(CHAT_VOICE, linked=linked, status="ready")
    storage = _fake_storage(monkeypatch, file)
    session = AsyncMock(spec=AsyncSession)
    await files.expire_photo(session, _job(file))
    if linked:
        storage.delete.assert_not_called()
        session.delete.assert_not_awaited()
    else:
        storage.delete.assert_called_once_with(file.key)
        session.delete.assert_awaited_once_with(file)


@pytest.mark.asyncio
async def test_voice_never_enters_photo_processing(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    file = _file(CHAT_VOICE, status="processing")
    storage = _fake_storage(monkeypatch, file)
    await files.process_photo(AsyncMock(spec=AsyncSession), _job(file))
    storage.read.assert_not_called()
    storage.write.assert_not_called()


@pytest.mark.asyncio
async def test_chat_purge_keeps_existing_photo_evidence_and_uses_raw_keys(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    voice = _file(CHAT_VOICE, linked=True)
    document = _file(CHAT_DOCUMENT, linked=True)
    photo = _file("chat_photo", linked=True)
    storage = Mock(spec=Storage)
    monkeypatch.setattr(retention, "Storage", lambda _: storage)
    session = AsyncMock(spec=AsyncSession)
    session.scalars.return_value = [photo.id]
    protected = await retention._purge_chat_objects(
        session, [voice, document, photo], cast("Settings", object())
    )
    assert protected == 1
    assert [call.args for call in storage.delete.call_args_list] == [
        (voice.key,),
        (document.key,),
        (photo.key + "/source",),
    ]


def test_voice_write_uses_single_private_object_without_photo_or_presign(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    storage = Storage.__new__(Storage)
    client = Mock()
    monkeypatch.setattr(storage, "client", client, raising=False)
    monkeypatch.setattr(storage, "settings", Mock(s3_bucket="test"), raising=False)
    voice = _file(CHAT_VOICE)
    pcm = b"\0\0"
    storage.write_chat_voice(voice.key, pcm)
    client.put_object.assert_called_once_with(
        Bucket="test",
        Key=voice.key,
        Body=pcm,
        ContentType="application/octet-stream",
        CacheControl="private, no-store",
    )
    client.generate_presigned_post.assert_not_called()


@pytest.mark.asyncio
@pytest.mark.parametrize("linked", [False, True])
async def test_ready_voice_draft_cancel_does_not_unlink_delivered_voice(
    monkeypatch: pytest.MonkeyPatch, *, linked: bool
) -> None:
    file = _file(CHAT_VOICE, linked=linked, status="ready")
    file.voice_digest = "0" * 64
    session = AsyncMock(spec=AsyncSession)
    monkeypatch.setattr(voice_reservations, "_lock_active_chat", AsyncMock())
    lock = AsyncMock(return_value=file)
    monkeypatch.setattr(voice_reservations, "_locked_file", lock)
    event = Mock()
    monkeypatch.setattr(voice_reservations, "add_message", event)
    scope = {"chat_id": uuid4(), "owner_id": uuid4(), "voice_id": file.id}
    if linked:
        with pytest.raises(ProblemError):
            await voice_reservations.cancel_chat_voice(session, **scope)
        assert file.status == "ready"
        event.assert_not_called()
    else:
        await voice_reservations.cancel_chat_voice(session, **scope)
        await voice_reservations.cancel_chat_voice(session, **scope)
        assert file.status == "rejected"
        assert file.voice_digest == "0" * 64
        event.assert_called_once_with(
            session, "files.cancel_chat_voice", {"file_id": str(file.id)}
        )
