"""Synthetic bounded playback: storage and authorization are fake ports."""

from dataclasses import replace
from hashlib import sha256
from uuid import UUID

import pytest

from campus.modules.chat.voice_pcm import VoicePcm
from campus.modules.chat.voice_playback import (
    VoicePlaybackIntegrityError,
    VoicePlaybackSource,
    read_verified_voice,
)

_PCM = b"\x00\x00\x01\x00"
_SOURCE = VoicePlaybackSource(
    session_id=UUID(int=1),
    chat_id=UUID(int=2),
    message_id=UUID(int=3),
    file_id=UUID(int=4),
    object_key="private-voice",
    pcm=VoicePcm(len(_PCM)),
    digest=sha256(_PCM).hexdigest(),
)


async def test_playback_reads_one_bounded_version_and_rechecks_access() -> None:
    calls: list[str] = []

    async def authorize() -> VoicePlaybackSource:
        calls.append("authorize")
        return _SOURCE

    async def reader(source: VoicePlaybackSource, max_bytes: int) -> bytes:
        calls.append("read")
        assert source == _SOURCE
        assert max_bytes == len(_PCM)
        return _PCM

    result = await read_verified_voice(authorize, reader)
    assert result is not None
    assert result.header == _SOURCE.pcm.wav_header()
    assert result.audio is _PCM
    assert result.content_length == _SOURCE.pcm.wav_byte_length
    assert calls == ["authorize", "read", "authorize"]


async def test_unauthorized_request_never_reads_storage() -> None:
    async def authorize() -> None:
        return None

    async def reader(_source: VoicePlaybackSource, _max_bytes: int) -> bytes:
        pytest.fail("denied requests must not access storage")

    assert await read_verified_voice(authorize, reader) is None


@pytest.mark.parametrize(
    "after",
    [
        None,
        replace(_SOURCE, session_id=UUID(int=9)),
        replace(_SOURCE, message_id=UUID(int=10)),
        replace(_SOURCE, object_key="different-private-voice"),
        replace(_SOURCE, digest="b" * 64),
    ],
)
async def test_changed_scope_or_object_releases_no_bytes(
    after: VoicePlaybackSource | None,
) -> None:
    grants = iter((_SOURCE, after))

    async def authorize() -> VoicePlaybackSource | None:
        return next(grants)

    async def reader(_source: VoicePlaybackSource, _max_bytes: int) -> bytes:
        return _PCM

    assert await read_verified_voice(authorize, reader) is None


@pytest.mark.parametrize("raw", [_PCM[:-1], b"\x02\x00\x03\x00", _PCM * 2])
async def test_mismatched_bytes_have_no_playable_response(raw: bytes) -> None:
    async def authorize() -> VoicePlaybackSource:
        return _SOURCE

    async def reader(_source: VoicePlaybackSource, _max_bytes: int) -> bytes:
        return raw

    with pytest.raises(VoicePlaybackIntegrityError):
        await read_verified_voice(authorize, reader)
