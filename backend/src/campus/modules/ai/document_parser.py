"""Entry point for the short-lived, bounded assistant preview parser.

Invoked as a script to avoid importing the API, configuration or provider.
It reads stdin and emits plain JSON; original bytes are never stored.
"""

import json
import resource
import sys
from collections.abc import Iterable, Iterator
from dataclasses import dataclass
from io import BytesIO
from pathlib import PurePosixPath
from xml.parsers import expat
from zipfile import ZipFile

from docx import Document
from docx.table import Table
from pypdf import PdfReader, apply_configuration

_PDF = "pdf"
_DOCX = "docx"
_TXT = "txt"
_DOCX_MAIN = (
    b"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"
)
_ZIP_ENCRYPTION_FLAG = 0x1


class RejectedDocumentError(ValueError):
    """The file is unsupported, unsafe, unreadable or over a preview limit."""


@dataclass(frozen=True, slots=True)
class Limits:
    chars: int
    bytes: int
    pages: int
    expanded: int
    archive_entries: int
    memory: int
    cpu_seconds: int


def _pdf_parts(data: bytes, limits: Limits) -> Iterator[str]:
    if not data.startswith(b"%PDF-"):
        raise RejectedDocumentError
    with apply_configuration(
        jbig2dec_binary=None,
        maximum_declared_stream_length=limits.expanded,
        zlib_maximum_output_length=limits.expanded,
        page_tree_maximum_entries=limits.pages * 2,
    ):
        reader = PdfReader(BytesIO(data), strict=True)
        if reader.is_encrypted or len(reader.pages) > limits.pages:
            raise RejectedDocumentError
        for page in reader.pages:
            yield page.extract_text()


def _forbid_doctype(*_args: object) -> None:
    raise RejectedDocumentError


def _check_xml(raw: bytes) -> None:
    parser = expat.ParserCreate()
    parser.StartDoctypeDeclHandler = _forbid_doctype
    parser.Parse(raw, True)


def _check_docx(data: bytes, limits: Limits) -> None:
    if not data.startswith(b"PK\x03\x04"):
        raise RejectedDocumentError
    with ZipFile(BytesIO(data)) as archive:
        entries = archive.infolist()
        if len(entries) > limits.archive_entries:
            raise RejectedDocumentError
        if sum(item.file_size for item in entries) > limits.expanded:
            raise RejectedDocumentError
        names: set[str] = set()
        for item in entries:
            name = item.filename.casefold()
            path = PurePosixPath(name)
            if (
                name in names
                or path.is_absolute()
                or ".." in path.parts
                or "\\" in name
                or "vbaproject" in name
                or "embeddings" in path.parts
                or "activex" in path.parts
                or item.flag_bits & _ZIP_ENCRYPTION_FLAG
            ):
                raise RejectedDocumentError
            names.add(name)
            if name.endswith((".xml", ".rels")):
                _check_xml(archive.read(item))
        if _DOCX_MAIN not in archive.read("[Content_Types].xml"):
            raise RejectedDocumentError


def _docx_parts(data: bytes, limits: Limits) -> Iterator[str]:
    _check_docx(data, limits)
    for item in Document(BytesIO(data)).iter_inner_content():
        if isinstance(item, Table):
            for row in item.rows:
                yield "\t".join(cell.text for cell in row.cells)
        else:
            yield item.text


def _checked(
    parts: Iterable[str], max_chars: int, *, pages: bool = False
) -> Iterator[str]:
    remaining = max_chars
    for part in parts:
        text = part.strip()
        if any(not char.isprintable() and not char.isspace() for char in text):
            raise RejectedDocumentError
        # PDF keeps a slot per page. TXT and DOCX join only non-empty parts.
        if not pages and not text:
            continue
        if pages or remaining < max_chars:
            remaining -= 1
        remaining -= len(text)
        if remaining < 0:
            raise RejectedDocumentError
        yield text


def preview_sections(
    data: bytes, file_format: str, limits: Limits
) -> list[dict[str, int | str]]:
    if not data or len(data) > limits.bytes:
        raise RejectedDocumentError
    if file_format == _PDF:
        # Preserve true PDF page numbers even when a page contains no text.
        texts = _checked(_pdf_parts(data, limits), limits.chars, pages=True)
        sections: list[dict[str, int | str]] = [
            {"page": page, "text": text} for page, text in enumerate(texts, 1)
        ]
    elif file_format in (_DOCX, _TXT):
        parts = (
            _docx_parts(data, limits)
            if file_format == _DOCX
            else data.decode("utf-8-sig").splitlines()
        )
        texts = _checked(parts, limits.chars)
        sections = [{"text": "\n".join(texts)}]
    else:
        raise RejectedDocumentError
    if not any(section["text"] for section in sections):
        raise RejectedDocumentError
    return sections


def main() -> int:
    try:
        file_format = sys.argv[1]
        limits = Limits(**json.loads(sys.argv[2]))
        resource.setrlimit(resource.RLIMIT_AS, (limits.memory, limits.memory))
        resource.setrlimit(
            resource.RLIMIT_CPU, (limits.cpu_seconds, limits.cpu_seconds)
        )
        resource.setrlimit(resource.RLIMIT_FSIZE, (0, 0))
        data = sys.stdin.buffer.read(limits.bytes + 1)
        sys.stdout.write(
            json.dumps(preview_sections(data, file_format, limits), ensure_ascii=True)
        )
    except Exception:
        # Parser errors can include source text; never emit them.
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
