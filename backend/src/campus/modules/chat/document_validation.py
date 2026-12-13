"""Format/size checks for an ordinary chat document, not a safety scan."""

import hashlib
import re
from collections.abc import AsyncIterable
from unicodedata import category, normalize
from urllib.parse import quote

DOCUMENT_MAX_BYTES = 10 * 1024 * 1024
DOCUMENT_MAX_PER_MESSAGE = 3
_MAX_NAME_BYTES = 180
_SUFFIX = {"application/pdf": ".pdf", "text/plain": ".txt"}
_PDF_HEADER = re.compile(rb"%PDF-(?:1\.[0-7]|2\.0)(?:\r\n|\r|\n)")


class InvalidDocumentError(ValueError):
    """Use a constant translated ProblemError, not this exception's message."""


class UnsupportedDocumentError(InvalidDocumentError):
    """Media type is outside this feature's deliberately narrow scope."""


class DocumentTooLargeError(InvalidDocumentError):
    """Hard streamed cap, independent of Content-Length."""


def document_name(name: str, media_type: str) -> str:
    suffix = _SUFFIX.get(media_type)
    if suffix is None:
        raise UnsupportedDocumentError
    if any(category(char).startswith("C") for char in name):
        raise InvalidDocumentError
    safe = normalize("NFC", name.strip())
    if (
        not safe
        or safe.startswith(".")
        or "/" in safe
        or "\\" in safe
        or len(safe.encode()) > _MAX_NAME_BYTES
        or not safe.casefold().endswith(suffix)
    ):
        raise InvalidDocumentError
    return safe


async def read_document(
    chunks: AsyncIterable[bytes], *, expected_size: int, media_type: str
) -> tuple[bytes, str]:
    if media_type not in _SUFFIX:
        raise UnsupportedDocumentError
    if expected_size > DOCUMENT_MAX_BYTES:
        raise DocumentTooLargeError
    if expected_size <= 0:
        raise InvalidDocumentError
    body = bytearray()
    digest = hashlib.sha256()
    async for chunk in chunks:
        new_size = len(body) + len(chunk)
        if new_size > DOCUMENT_MAX_BYTES:
            raise DocumentTooLargeError
        if new_size > expected_size:
            raise InvalidDocumentError
        body.extend(chunk)
        digest.update(chunk)
    if len(body) != expected_size:
        raise InvalidDocumentError
    if media_type == "application/pdf":
        if not _PDF_HEADER.match(body) or not body[-1024:].rstrip(
            b"\x00\x09\x0a\x0c\x0d\x20"
        ).endswith(b"%%EOF"):
            raise InvalidDocumentError
    else:
        try:
            decoded = body.decode("utf-8-sig")
        except UnicodeDecodeError as exc:
            raise InvalidDocumentError from exc
        if not decoded.strip() or any(
            category(char) == "Cc" and char not in "\r\n\t" for char in decoded
        ):
            raise InvalidDocumentError
    return bytes(body), digest.hexdigest()


def document_headers(name: str, media_type: str, actual_size: int) -> dict[str, str]:
    checked = document_name(name, media_type)
    return {
        "Cache-Control": "private, no-store",
        "X-Content-Type-Options": "nosniff",
        "Content-Disposition": (
            f'attachment; filename="document{_SUFFIX[media_type]}"; '
            f"filename*=UTF-8''{quote(checked, safe='')}"
        ),
        "Content-Length": str(actual_size),
    }
