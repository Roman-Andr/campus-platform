"""In-process assembly of bounded, authorized ordinary-chat WAV playback."""

from collections.abc import Awaitable, Callable
from dataclasses import dataclass
from hashlib import sha256
from hmac import compare_digest
from uuid import UUID

from campus.modules.chat.voice_pcm import VoicePcm


@dataclass(frozen=True, slots=True)
class VoicePlaybackSource:
    """A current, exact grant, constructed by the route's authorization query.

    Include the authenticated session as well as the chat, message and file.
    The private object address must never reach the wire.
    """

    session_id: UUID
    chat_id: UUID
    message_id: UUID
    file_id: UUID
    object_key: str
    pcm: VoicePcm
    digest: str


@dataclass(frozen=True, slots=True)
class VerifiedVoicePlayback:
    """Two chunks avoid allocating a second full-size copy of the audio."""

    header: bytes
    audio: bytes

    @property
    def content_length(self) -> int:
        return len(self.header) + len(self.audio)


class VoicePlaybackIntegrityError(ValueError):
    """Stored voice bytes do not match their sealed metadata."""


type AuthorizeVoicePlayback = Callable[[], Awaitable[VoicePlaybackSource | None]]
type ReadVoiceVersion = Callable[[VoicePlaybackSource, int], Awaitable[bytes]]


async def read_verified_voice(
    authorize: AuthorizeVoicePlayback,
    read_version: ReadVoiceVersion,
) -> VerifiedVoicePlayback | None:
    """Recheck the same grant after private I/O, before releasing any bytes.

    The caller binds both callbacks to its request, holds a bounded playback
    admission lease for the response and closes each authorization transaction
    before storage I/O. The reader must enforce the cumulative byte ceiling
    and bind the object read to a version observed from storage (never a
    presign). That storage version is not part of the database grant.
    """

    grant = await authorize()
    if grant is None:
        return None

    raw = await read_version(grant, grant.pcm.byte_length)
    matches = len(raw) == grant.pcm.byte_length and compare_digest(
        sha256(raw).hexdigest(), grant.digest
    )
    if await authorize() != grant:
        return None
    if not matches:
        raise VoicePlaybackIntegrityError("Stored voice does not match its metadata")

    return VerifiedVoicePlayback(header=grant.pcm.wav_header(), audio=raw)
