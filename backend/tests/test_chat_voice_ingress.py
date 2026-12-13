"""Local synthetic streams for bounded voice PCM intake."""

import asyncio
from collections.abc import AsyncIterator
from hashlib import sha256

import pytest

from campus.modules.chat.voice_ingress import (
    InvalidVoicePcmError,
    VoicePcmDeadlineError,
    read_voice_pcm,
)
from campus.modules.chat.voice_pcm import PCM_MAX_BYTES


async def _chunks(*parts: bytes) -> AsyncIterator[bytes]:
    for part in parts:
        yield part


def _deadline() -> float:
    return asyncio.get_running_loop().time() + 5


@pytest.mark.asyncio
async def test_frame_may_cross_transport_chunks() -> None:
    sample = b"\x01\x00\xff\x7f"
    body, digest = await read_voice_pcm(
        _chunks(sample[:1], b"", sample[1:]),
        expected_size=len(sample),
        deadline=_deadline(),
    )
    assert body == sample
    assert digest == sha256(sample).hexdigest()


@pytest.mark.asyncio
async def test_maximum_and_minimum() -> None:
    for size in (2, PCM_MAX_BYTES):
        sample = bytes(size)
        body, digest = await read_voice_pcm(
            _chunks(sample), expected_size=size, deadline=_deadline()
        )
        assert body == sample
        assert digest == sha256(sample).hexdigest()


@pytest.mark.asyncio
async def test_invalid_declared_size_before_iteration() -> None:
    async def unexpected() -> AsyncIterator[bytes]:
        pytest.fail("invalid declaration must not consume the stream")
        yield b""  # pragma: no cover

    for size in (-2, 0, 1, 3, PCM_MAX_BYTES + 2):
        with pytest.raises(InvalidVoicePcmError):
            await read_voice_pcm(unexpected(), expected_size=size, deadline=_deadline())


@pytest.mark.asyncio
async def test_missing_short_and_oversized_bodies() -> None:
    oversized = bytes(PCM_MAX_BYTES + 2)
    for parts in ((), (b"\0",), (b"\0\0", b"\x01"), (oversized,)):
        with pytest.raises(InvalidVoicePcmError):
            await read_voice_pcm(_chunks(*parts), expected_size=2, deadline=_deadline())


@pytest.mark.asyncio
async def test_expired_deadline_does_not_consume_body() -> None:
    async def unexpected() -> AsyncIterator[bytes]:
        pytest.fail("elapsed deadline must not consume the stream")
        yield b""  # pragma: no cover

    loop = asyncio.get_running_loop()
    for deadline in (loop.time() - 1, float("nan"), float("inf")):
        with pytest.raises(VoicePcmDeadlineError):
            await read_voice_pcm(unexpected(), expected_size=2, deadline=deadline)


@pytest.mark.asyncio
async def test_exact_length_does_not_bypass_deadline_waiting_for_eof() -> None:
    async def no_eof() -> AsyncIterator[bytes]:
        yield b"\x00\x00"
        await asyncio.Event().wait()

    with pytest.raises(VoicePcmDeadlineError):
        await read_voice_pcm(
            no_eof(),
            expected_size=2,
            deadline=asyncio.get_running_loop().time() + 0.05,
        )


@pytest.mark.asyncio
async def test_cancellation_remains_external_cancellation() -> None:
    entered = asyncio.Event()

    async def slow() -> AsyncIterator[bytes]:
        yield b"\x01"
        entered.set()
        await asyncio.Event().wait()

    task = asyncio.create_task(
        read_voice_pcm(slow(), expected_size=2, deadline=_deadline())
    )
    await asyncio.wait_for(entered.wait(), 1)
    task.cancel()
    with pytest.raises(asyncio.CancelledError):
        await task
