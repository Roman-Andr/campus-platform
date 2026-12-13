"""The ordinary chat document boundary permits only bounded, inert downloads."""

from collections.abc import AsyncIterator

import pytest

from campus.modules.chat.document_validation import (
    DOCUMENT_MAX_BYTES,
    DocumentTooLargeError,
    InvalidDocumentError,
    UnsupportedDocumentError,
    document_headers,
    document_name,
    read_document,
)


async def chunks(*parts: bytes) -> AsyncIterator[bytes]:
    for part in parts:
        yield part


@pytest.mark.parametrize(
    "name",
    ["../letter.txt", r"a\letter.txt", ".hidden.txt", "a.txt\r\n", "a\u202e.txt"],
)
def test_rejects_cloaked_or_path_like_names(name: str) -> None:
    with pytest.raises(InvalidDocumentError):
        document_name(name, "text/plain")


def test_download_headers_force_attachment_without_unicode_in_ascii_fallback() -> None:
    data = document_headers("Заметка.pdf", "application/pdf", 123)
    assert data["Content-Disposition"] == (
        'attachment; filename="document.pdf"; '
        "filename*=UTF-8''%D0%97%D0%B0%D0%BC%D0%B5%D1%82%D0%BA%D0%B0.pdf"
    )
    assert data["Cache-Control"] == "private, no-store"
    assert data["X-Content-Type-Options"] == "nosniff"
    assert data["Content-Length"] == "123"


async def test_pdf_and_utf8_text_are_bounded_and_unchanged() -> None:
    pdf = b"%PDF-1.7\nfixture\n%%EOF\n"
    actual, digest = await read_document(
        chunks(pdf[:6], pdf[6:]), expected_size=len(pdf), media_type="application/pdf"
    )
    assert actual == pdf
    assert len(digest) == 64
    data = "Тест\nCampus".encode()
    actual, second = await read_document(
        chunks(data[:1], data[1:]), expected_size=len(data), media_type="text/plain"
    )
    assert actual == data
    assert digest != second


@pytest.mark.parametrize(
    ("data", "media"),
    [
        (b"\xfftext", "text/plain"),
        (b"good\0bad", "text/plain"),
        (b"hello", "application/pdf"),
        (b"%PDF-1.7\nunterminated", "application/pdf"),
    ],
)
async def test_rejects_malformed_or_mislabeled_content(data: bytes, media: str) -> None:
    with pytest.raises(InvalidDocumentError):
        await read_document(chunks(data), expected_size=len(data), media_type=media)


async def test_stream_limit_and_declared_size_independent_of_headers() -> None:
    with pytest.raises(DocumentTooLargeError):
        await read_document(
            chunks(b"x" * (DOCUMENT_MAX_BYTES + 1)),
            expected_size=DOCUMENT_MAX_BYTES,
            media_type="text/plain",
        )
    with pytest.raises(InvalidDocumentError):
        await read_document(chunks(b"abc"), expected_size=4, media_type="text/plain")
    with pytest.raises(UnsupportedDocumentError):
        await read_document(chunks(b"abc"), expected_size=3, media_type="text/html")
