"""Authenticated, transient document preview. No uploaded object is retained."""

import asyncio
import json
import math
import sys
from contextlib import suppress
from dataclasses import asdict
from enum import StrEnum
from pathlib import Path

from fastapi import APIRouter, Request, Response
from pydantic import BaseModel, TypeAdapter, ValidationError
from redis.exceptions import RedisError

from campus.core import clock
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.web import (
    ApiRoute,
    CurrentUser,
    DbSession,
    Problem,
    ProblemError,
    ProblemType,
    RedisClient,
)
from campus.core.web.auth import RATE_LIMITED
from campus.modules.ai.document_parser import Limits

_TOO_LARGE = ProblemType(
    "assistant_document_too_large", 413, N_("The file is too large to preview.")
)
_UNREADABLE = ProblemType(
    "assistant_document_unreadable",
    422,
    N_("No readable text could be extracted within the document preview limits."),
)
_PREVIEW_UNAVAILABLE = ProblemType(
    "assistant_document_preview_unavailable",
    503,
    N_("Document preview is temporarily unavailable."),
)
_UNSUPPORTED = ProblemType(
    "assistant_document_unsupported", 415, N_("Choose a PDF, DOCX or UTF-8 TXT file.")
)
_BINARY = "application/octet-stream"
_SECONDS_PER_MINUTE = 60


class AssistantDocumentFormat(StrEnum):
    PDF = "pdf"
    DOCX = "docx"
    TXT = "txt"


class AssistantDocumentSection(BaseModel):
    page: int | None = None
    text: str


class AssistantDocumentPreview(BaseModel):
    sections: list[AssistantDocumentSection]
    excerpt_max_chars: int


class DocumentPreviewRoute(ApiRoute):
    requires_idempotency_key = False


router = APIRouter(route_class=DocumentPreviewRoute)
_SECTIONS = TypeAdapter(list[AssistantDocumentSection])


async def _limit(
    redis: RedisClient, principal: CurrentUser, settings: Settings
) -> None:
    now = int(clock.now().timestamp())
    bucket, elapsed = divmod(now, _SECONDS_PER_MINUTE)
    key = f"assistant:document-preview:{principal.user_id}:{bucket}"
    try:
        async with redis.pipeline(transaction=True) as pipeline:
            pipeline.incr(key)
            pipeline.expire(key, _SECONDS_PER_MINUTE)
            count, _expires = await pipeline.execute()
    except RedisError:
        raise ProblemError(_PREVIEW_UNAVAILABLE) from None
    if count > settings.assistant_document_previews_per_minute:
        raise ProblemError(
            RATE_LIMITED, headers={"Retry-After": str(_SECONDS_PER_MINUTE - elapsed)}
        )


async def _body(request: Request, settings: Settings) -> bytes:
    mime = request.headers.get("content-type", "").partition(";")[0].strip().lower()
    if mime != _BINARY or request.headers.get("content-encoding"):
        raise ProblemError(_UNSUPPORTED)
    limit = settings.assistant_document_max_bytes
    provided = request.headers.get("content-length")
    if provided is not None:
        try:
            declared = int(provided)
        except ValueError:
            raise ProblemError(_UNSUPPORTED) from None
        if declared < 0:
            raise ProblemError(_UNSUPPORTED)
        if declared > limit:
            raise ProblemError(_TOO_LARGE)
    data = bytearray()
    try:
        async with asyncio.timeout(
            settings.assistant_document_read_timeout.total_seconds()
        ):
            async for part in request.stream():
                if len(data) + len(part) > limit:
                    raise ProblemError(_TOO_LARGE)
                data.extend(part)
    except TimeoutError:
        raise ProblemError(_UNREADABLE) from None
    return bytes(data)


def _slots(request: Request, settings: Settings) -> asyncio.BoundedSemaphore:
    slots: asyncio.BoundedSemaphore | None = getattr(
        request.app.state, "assistant_document_slots", None
    )
    if slots is None:
        slots = asyncio.BoundedSemaphore(settings.assistant_document_concurrency)
        request.app.state.assistant_document_slots = slots
    return slots


async def _extract(
    data: bytes, file_format: AssistantDocumentFormat, settings: Settings
) -> list[AssistantDocumentSection]:
    seconds = settings.assistant_document_parse_timeout.total_seconds()
    limits = Limits(
        chars=settings.assistant_document_preview_chars,
        bytes=settings.assistant_document_max_bytes,
        pages=settings.assistant_document_max_pdf_pages,
        expanded=settings.assistant_document_max_expanded_bytes,
        archive_entries=settings.assistant_document_max_archive_entries,
        memory=settings.assistant_document_memory_bytes,
        cpu_seconds=math.ceil(seconds),
    )
    try:
        process = await asyncio.create_subprocess_exec(
            sys.executable,
            "-I",
            str(Path(__file__).with_name("document_parser.py")),
            file_format.value,
            json.dumps(asdict(limits)),
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.DEVNULL,
            env={},
        )
    except OSError:
        raise ProblemError(_PREVIEW_UNAVAILABLE) from None
    try:
        async with asyncio.timeout(seconds):
            output, _ = await process.communicate(data)
        if process.returncode:
            raise ProblemError(_UNREADABLE)
        return _SECTIONS.validate_json(output)
    except TimeoutError, ValidationError:
        raise ProblemError(_UNREADABLE) from None
    finally:
        if process.returncode is None:
            with suppress(ProcessLookupError):
                process.kill()
            await asyncio.shield(process.wait())


@router.post(
    "/me/assistant/document-preview/{file_format}",
    responses={
        413: {"model": Problem},
        415: {"model": Problem},
        422: {"model": Problem},
        429: {"model": Problem},
        503: {"model": Problem},
    },
    openapi_extra={
        "requestBody": {
            "required": True,
            "content": {_BINARY: {"schema": {"type": "string", "format": "binary"}}},
        }
    },
)
async def preview_assistant_document(  # noqa: PLR0913 - API dependencies
    *,
    file_format: AssistantDocumentFormat,
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    redis: RedisClient,
) -> AssistantDocumentPreview:
    """Preview bounded text from one uploaded document without retaining the file."""
    settings: Settings = request.app.state.settings
    # Authentication and account gates ran in ApiRoute. Extraction does not
    # need a database connection, provider access, or a stored file.
    await session.rollback()
    await _limit(redis, principal, settings)
    slots = _slots(request, settings)
    if slots.locked():
        raise ProblemError(RATE_LIMITED, headers={"Retry-After": "1"})
    async with slots:
        raw = await _body(request, settings)
        sections = await _extract(raw, file_format, settings)
    response.headers["Cache-Control"] = "private, no-store"
    return AssistantDocumentPreview(
        sections=sections, excerpt_max_chars=settings.assistant_document_excerpt_chars
    )
