"""Bounded, account- and filter-bound bookmarks for a mixed timeline."""

import hashlib
from base64 import b64decode, urlsafe_b64encode
from binascii import Error as Base64Error
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from enum import IntEnum, StrEnum
from struct import Struct
from uuid import UUID

from campus.core.config import Settings
from campus.core.sealing import Keyring, SealedValueUnreadableError
from campus.core.web import ProblemError
from campus.core.web.pagination import INVALID_CURSOR, cursor_key

_SCOPE = b"subscription-feed:v1:"
_EPOCH = datetime(1970, 1, 1, tzinfo=UTC)
_MICROSECOND = timedelta(microseconds=1)
_PAYLOAD = Struct(">qq16sB")
_CURSOR_LIMIT = 128


class TimelineFilter(StrEnum):
    ALL = "all"
    LISTINGS = "listings"
    PAGES = "pages"


class TimelineSource(IntEnum):
    LISTING = 1
    POST = 2
    POLL = 3


@dataclass(frozen=True, slots=True)
class TimelinePosition:
    snapshot: datetime
    created_at: datetime
    id: UUID
    source: TimelineSource


def _ring(settings: Settings) -> Keyring:
    return Keyring([hashlib.sha256(_SCOPE + cursor_key(settings)).digest()])


def _associated_data(viewer: UUID, mode: TimelineFilter) -> bytes:
    return _SCOPE + viewer.bytes + mode.value.encode()


def encode_position(
    settings: Settings,
    viewer: UUID,
    mode: TimelineFilter,
    position: TimelinePosition,
) -> str:
    payload = _PAYLOAD.pack(
        (position.snapshot - _EPOCH) // _MICROSECOND,
        (position.created_at - _EPOCH) // _MICROSECOND,
        position.id.bytes,
        position.source,
    )
    return urlsafe_b64encode(
        _ring(settings).seal(payload, _associated_data(viewer, mode))
    ).decode()


def decode_position(
    settings: Settings,
    viewer: UUID,
    mode: TimelineFilter,
    token: str,
    *,
    now: datetime,
) -> TimelinePosition:
    if not token or len(token) > _CURSOR_LIMIT:
        raise ProblemError(INVALID_CURSOR)
    try:
        sealed = b64decode(token, altchars=b"-_", validate=True)
        payload = _ring(settings).open(sealed, _associated_data(viewer, mode))
        if len(payload) != _PAYLOAD.size:
            raise ValueError
        as_of, time, item_id, source = _PAYLOAD.unpack(payload)
        snapshot, created_at = (
            _EPOCH + timedelta(microseconds=value) for value in (as_of, time)
        )
        if (
            created_at > snapshot
            or not timedelta() <= now - snapshot <= settings.feed_snapshot_ttl
        ):
            raise ValueError
        return TimelinePosition(
            snapshot, created_at, UUID(bytes=item_id), TimelineSource(source)
        )
    except Base64Error, SealedValueUnreadableError, OverflowError, ValueError:
        raise ProblemError(INVALID_CURSOR) from None
