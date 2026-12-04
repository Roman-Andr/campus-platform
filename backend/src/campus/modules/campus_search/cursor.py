"""Opaque search cursors freeze ranks without storing queries or vectors."""

import base64
import hashlib
from datetime import datetime
from uuid import UUID

from campus.core.config import Settings
from campus.core.sealing import Keyring, SealedValueUnreadableError
from campus.core.web import ProblemError
from campus.core.web.pagination import INVALID_CURSOR, cursor_key
from campus.modules.campus_search.ranking import Candidate

# A result ID, match ID and semantic-only flag.
_CANDIDATE_BYTES = 33


def _cipher(settings: Settings) -> Keyring:
    return Keyring([hashlib.sha256(b"campus-search:" + cursor_key(settings)).digest()])


def encode_cursor(
    settings: Settings, context: bytes, snapshot: datetime, candidates: list[Candidate]
) -> str:
    packed = b"".join(
        item.id.bytes + item.match_id.bytes + bytes([item.semantic_only])
        for item in candidates
    )
    sealed = _cipher(settings).seal(
        snapshot.isoformat().encode() + b"\n" + packed, context
    )
    return base64.urlsafe_b64encode(sealed).decode()


def decode_cursor(
    settings: Settings, context: bytes, cursor: str
) -> tuple[datetime, list[Candidate]]:
    try:
        plain = _cipher(settings).open(base64.urlsafe_b64decode(cursor), context)
        timestamp, packed = plain.split(b"\n", 1)
        return datetime.fromisoformat(timestamp.decode()), [
            Candidate(
                UUID(bytes=packed[offset : offset + 16]),
                UUID(bytes=packed[offset + 16 : offset + 32]),
                bool(packed[offset + 32]),
            )
            for offset in range(0, len(packed), _CANDIDATE_BYTES)
        ]
    except ValueError, SealedValueUnreadableError:
        raise ProblemError(INVALID_CURSOR) from None
