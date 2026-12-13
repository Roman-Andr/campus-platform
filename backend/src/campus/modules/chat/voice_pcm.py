"""Fixed-profile metadata for raw ordinary-chat voice drafts.

This module validates an observed byte count, not an upload declaration. It
does not read, buffer, recognize or decode an audio payload. Every complete
signed 16-bit sample is valid in the one supported raw profile.
"""

from dataclasses import dataclass
from struct import Struct

PCM_SAMPLE_RATE = 16_000
PCM_CHANNELS = 1
PCM_BYTES_PER_SAMPLE = 2
PCM_BITS_PER_SAMPLE = PCM_BYTES_PER_SAMPLE * 8
PCM_BYTES_PER_FRAME = PCM_CHANNELS * PCM_BYTES_PER_SAMPLE
PCM_BYTES_PER_SECOND = PCM_SAMPLE_RATE * PCM_BYTES_PER_FRAME
PCM_MAX_SECONDS = 60
PCM_MAX_BYTES = PCM_MAX_SECONDS * PCM_BYTES_PER_SECOND

_WAV_HEADER = Struct("<4sI4s4sIHHIIHH4sI")
WAV_HEADER_BYTES = _WAV_HEADER.size
_RIFF_CHUNK_OVERHEAD = WAV_HEADER_BYTES - 8
_MILLISECONDS_PER_SECOND = 1_000


@dataclass(frozen=True, slots=True)
class VoicePcm:
    """Derived only from the exact count of raw PCM bytes accepted by the server."""

    byte_length: int

    def __post_init__(self) -> None:
        length = self.byte_length
        if (
            not isinstance(length, int)
            or isinstance(length, bool)
            or not PCM_BYTES_PER_FRAME <= length <= PCM_MAX_BYTES
            or length % PCM_BYTES_PER_FRAME
        ):
            raise ValueError("Invalid raw PCM voice size")

    @property
    def frames(self) -> int:
        return self.byte_length // PCM_BYTES_PER_FRAME

    @property
    def duration_ms(self) -> int:
        """Round up so one legal frame never appears as zero milliseconds."""
        numerator = self.frames * _MILLISECONDS_PER_SECOND
        return (numerator + PCM_SAMPLE_RATE - 1) // PCM_SAMPLE_RATE

    @property
    def wav_byte_length(self) -> int:
        return WAV_HEADER_BYTES + self.byte_length

    def wav_header(self) -> bytes:
        """Build only the canonical prefix; caller streams exact raw bytes next."""
        return _WAV_HEADER.pack(
            b"RIFF",
            _RIFF_CHUNK_OVERHEAD + self.byte_length,
            b"WAVE",
            b"fmt ",
            16,
            1,
            PCM_CHANNELS,
            PCM_SAMPLE_RATE,
            PCM_BYTES_PER_SECOND,
            PCM_BYTES_PER_FRAME,
            PCM_BITS_PER_SAMPLE,
            b"data",
            self.byte_length,
        )
