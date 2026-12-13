"""Pure metadata tests: no recording, WAV parsing or sample payload."""

from typing import cast

import pytest

from campus.modules.chat.voice_pcm import PCM_MAX_BYTES, WAV_HEADER_BYTES, VoicePcm


def test_minimum_complete_frame() -> None:
    pcm = VoicePcm(2)
    assert pcm.frames == 1
    assert pcm.duration_ms == 1
    assert pcm.wav_byte_length == 46


def test_duration_uses_integer_ceiling_at_millisecond_boundaries() -> None:
    assert VoicePcm(30).duration_ms == 1
    assert VoicePcm(32).duration_ms == 1
    assert VoicePcm(34).duration_ms == 2
    assert VoicePcm(32_000).duration_ms == 1_000
    assert VoicePcm(32_002).duration_ms == 1_001


def test_maximum_complete_frame() -> None:
    assert PCM_MAX_BYTES == 1_920_000
    pcm = VoicePcm(PCM_MAX_BYTES)
    assert pcm.frames == 960_000
    assert pcm.duration_ms == 60_000
    assert pcm.wav_byte_length == 1_920_044


def test_invalid_raw_sizes_and_types() -> None:
    for value in (
        -2,
        -1,
        0,
        1,
        3,
        PCM_MAX_BYTES - 1,
        PCM_MAX_BYTES + 1,
        PCM_MAX_BYTES + 2,
    ):
        with pytest.raises(ValueError, match="Invalid raw PCM voice size"):
            VoicePcm(value)
    for value in (True, False, cast(int, 2.0), cast(int, "2")):
        with pytest.raises(ValueError, match="Invalid raw PCM voice size"):
            VoicePcm(value)


def test_exact_canonical_wave_fields_and_offsets() -> None:
    for size in (2, 34, 1_920_000):
        pcm = VoicePcm(size)
        header = pcm.wav_header()
        assert len(header) == WAV_HEADER_BYTES == 44
        assert header[0:4] == b"RIFF"
        assert int.from_bytes(header[4:8], "little") == 36 + size
        assert header[8:12] == b"WAVE"
        assert header[12:16] == b"fmt "
        assert int.from_bytes(header[16:20], "little") == 16
        assert int.from_bytes(header[20:22], "little") == 1  # PCM
        assert int.from_bytes(header[22:24], "little") == 1  # channel
        assert int.from_bytes(header[24:28], "little") == 16_000
        assert int.from_bytes(header[28:32], "little") == 32_000
        assert int.from_bytes(header[32:34], "little") == 2
        assert int.from_bytes(header[34:36], "little") == 16
        assert header[36:40] == b"data"
        assert int.from_bytes(header[40:44], "little") == size
