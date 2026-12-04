"""Extract supported document text from its bytes."""

from collections.abc import Iterable, Iterator
from io import BytesIO
from zipfile import ZipFile

from docx import Document
from docx.table import Table
from pypdf import PdfReader


class UnreadableDocumentError(ValueError):
    pass


def _docx_text(data: bytes, max_expanded_bytes: int) -> Iterator[str]:
    with ZipFile(BytesIO(data)) as archive:
        if sum(entry.file_size for entry in archive.infolist()) > max_expanded_bytes:
            raise UnreadableDocumentError
    for item in Document(BytesIO(data)).iter_inner_content():
        if isinstance(item, Table):
            for row in item.rows:
                yield "\t".join(cell.text for cell in row.cells)
        else:
            yield item.text


def _read_text(parts: Iterable[str], max_chars: int) -> str:
    result: list[str] = []
    length = 0
    for part in parts:
        cleaned = part.strip()
        if cleaned:
            length += len(cleaned) + 1
            if length > max_chars or "\x00" in cleaned:
                raise UnreadableDocumentError
            result.append(cleaned)
    if not result:
        raise UnreadableDocumentError
    return "\n".join(result)


def extract(data: bytes, max_chars: int, max_expanded_bytes: int) -> tuple[str, str]:
    try:
        if data.startswith(b"%PDF-"):
            pages = PdfReader(BytesIO(data)).pages
            return "application/pdf", _read_text(
                (page.extract_text() for page in pages), max_chars
            )
        if data.startswith(b"PK\x03\x04"):
            return (
                "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
                _read_text(_docx_text(data, max_expanded_bytes), max_chars),
            )
        text = data.decode("utf-8-sig")
        if any(not char.isprintable() and not char.isspace() for char in text):
            raise UnreadableDocumentError
        return "text/plain", _read_text(text.splitlines(), max_chars)
    except UnreadableDocumentError:
        raise
    except Exception as error:
        # Both extractors can raise different exceptions for malformed files.
        raise UnreadableDocumentError from error


def fragments(text: str, size: int, overlap: int) -> Iterator[str]:
    start = 0
    while start < len(text):
        end = min(start + size, len(text))
        if end < len(text):
            boundary = text.rfind(" ", start + size // 2, end)
            if boundary != -1:
                end = boundary
        if chunk := text[start:end].strip():
            yield chunk
        if end == len(text):
            break
        start = max(start + 1, end - overlap)
