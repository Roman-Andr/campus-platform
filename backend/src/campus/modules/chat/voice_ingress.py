"""Bounded in-memory intake of raw ordinary-chat PCM16LE audio."""

import asyncio
import math
from collections.abc import AsyncIterable
from hashlib import sha256

from campus.modules.chat.voice_pcm import VoicePcm


class InvalidVoicePcmError(ValueError):
    """The declared or observed PCM size is invalid."""


class VoicePcmDeadlineError(TimeoutError):
    """The absolute intake deadline elapsed."""


async def read_voice_pcm(
    chunks: AsyncIterable[bytes], *, expected_size: int, deadline: float
) -> tuple[bytes, str]:
    """Return sealed bytes and observed SHA-256 only after exact EOF.

    The caller sets a finite absolute deadline on the running event loop's
    monotonic clock and holds a bounded admission slot from before iteration
    until releasing the sealed result. This function neither owns the input
    iterator nor closes the HTTP receive channel, and doesn't hold a DB lease
    or persist temporary data. Conversion briefly takes two size-bounded
    buffers in addition to one upstream chunk. The upstream HTTP layer still
    owns framing and the memory for each received chunk.
    """
    try:
        profile = VoicePcm(expected_size)
    except ValueError:
        raise InvalidVoicePcmError("Invalid declared PCM size") from None
    expected_size = profile.byte_length

    loop = asyncio.get_running_loop()
    if not math.isfinite(deadline) or loop.time() >= deadline:
        raise VoicePcmDeadlineError("PCM intake deadline elapsed")

    digest = sha256()
    body = bytearray(expected_size)
    observed = 0
    timer = asyncio.timeout_at(deadline)
    try:
        async with timer:
            async for chunk in chunks:
                # Check the absolute deadline also for a producer that yields
                # immediately without giving the loop timer a chance to run.
                if loop.time() >= deadline:
                    raise VoicePcmDeadlineError("PCM intake deadline elapsed")
                end = observed + len(chunk)
                if end > expected_size:
                    raise InvalidVoicePcmError("PCM exceeds the declared size")
                body[observed:end] = chunk
                digest.update(chunk)
                observed = end
            if loop.time() >= deadline:
                raise VoicePcmDeadlineError("PCM intake deadline elapsed")
            if observed != expected_size:
                raise InvalidVoicePcmError("PCM does not match the declared size")
            sealed = bytes(body)
            checksum = digest.hexdigest()
            if loop.time() >= deadline:
                raise VoicePcmDeadlineError("PCM intake deadline elapsed")
    except TimeoutError:
        if timer.expired():
            raise VoicePcmDeadlineError("PCM intake deadline elapsed") from None
        raise
    return sealed, checksum
