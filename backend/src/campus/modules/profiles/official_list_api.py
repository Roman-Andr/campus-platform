"""TOTP-protected upload, submission and report endpoints for official lists."""

from http import HTTPStatus
from typing import Any
from uuid import UUID

from botocore.exceptions import ClientError
from fastapi import Depends, Request, Response
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import func, select

from campus.core import clock
from campus.core.config import Settings
from campus.core.deadlines import schedule_deadline
from campus.core.i18n import N_
from campus.core.outbox import add_message
from campus.core.storage import Storage, storage_io
from campus.core.web import (
    DbSession,
    Instant,
    Problem,
    ProblemError,
    ProblemType,
    api_router,
)
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import (
    EXPIRE_OFFICIAL_LIST,
    PROCESS_OFFICIAL_LIST,
    AreaKind,
    ListFailure,
    ListStatus,
    OfficialListUpload,
    Permissions,
    Role,
    RowFailure,
    audit_official_list,
    locked_upload,
    require_roles,
)
from campus.modules.university import Dormitory, Faculty

UNAVAILABLE = ProblemType(
    "official_list_unavailable", 503, N_("Official list storage is unavailable.")
)
SOURCE_MISSING = ProblemType(
    "official_list_source_missing", 409, N_("Upload the CSV file first.")
)
UPLOAD_EXPIRED = ProblemType(
    "official_list_upload_expired", 409, N_("The CSV upload link has expired.")
)
TOO_LARGE = ProblemType(
    "official_list_too_large",
    413,
    N_("The CSV file exceeds the allowed size."),
    N_("Choose a CSV file no larger than {max_bytes} bytes."),
)

router = api_router(
    prefix="/official-affiliation-lists",
    tags=["administration"],
    dependencies=[Depends(require_roles(Role.ADMINISTRATOR))],
    responses={404: {"model": Problem}},
)


class OfficialListInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    kind: AreaKind
    area_id: UUID
    size: int = Field(gt=0, description="Size of the UTF-8 CSV in bytes.")


class OfficialListRowError(BaseModel):
    row: int
    code: RowFailure


class OfficialListReport(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: UUID
    kind: AreaKind
    area_id: UUID
    status: ListStatus
    failure: ListFailure | None
    matched: int
    confirmed: int
    not_found: int
    error_count: int = Field(
        description="Total invalid rows, including omitted details."
    )
    errors: list[OfficialListRowError]


class OfficialListForm(BaseModel):
    id: UUID
    url: str
    fields: dict[str, str]
    expires_at: Instant


def _storage(settings: Settings) -> Storage:
    if settings.affiliation_list_secret is None:
        raise ProblemError(UNAVAILABLE)
    try:
        return Storage(settings)
    except RuntimeError:
        raise ProblemError(UNAVAILABLE) from None


def _check_size(size: int, settings: Settings) -> None:
    if size > settings.affiliation_list_max_bytes:
        raise ProblemError(TOO_LARGE, max_bytes=settings.affiliation_list_max_bytes)


@router.post(
    "",
    status_code=201,
    responses={413: {"model": Problem}, 503: {"model": Problem}},
)
async def start_official_list(
    data: OfficialListInput,
    request: Request,
    response: Response,
    session: DbSession,
    permissions: Permissions,
) -> OfficialListForm:
    """Create a signed S3 POST form for one area's UTF-8 CSV.

    The file must start with the header `email,area_id`. Use the selected
    area UUID in every row. Send the S3 form fields first and the file last.
    """
    settings: Settings = request.app.state.settings
    _check_size(data.size, settings)
    model = Dormitory if data.kind == AreaKind.DORMITORY else Faculty
    if await session.get(model, data.area_id) is None:
        raise ProblemError(NOT_FOUND)
    storage = _storage(settings)
    upload = OfficialListUpload(
        kind=data.kind,
        dormitory_id=data.area_id if data.kind == AreaKind.DORMITORY else None,
        faculty_id=data.area_id if data.kind == AreaKind.FACULTY else None,
        owner_id=permissions.user_id,
        upload_expires_at=clock.now() + settings.affiliation_list_upload_ttl,
    )
    session.add(upload)
    await session.flush()
    post: dict[str, Any] = await storage_io(
        storage.upload_form,
        upload.source_key,
        settings.affiliation_list_max_bytes,
        settings.affiliation_list_upload_ttl,
    )
    await schedule_deadline(
        session,
        EXPIRE_OFFICIAL_LIST,
        upload.upload_expires_at,
        {"upload_id": str(upload.id)},
    )
    response.headers["Cache-Control"] = "private, no-store"
    return OfficialListForm(
        id=upload.id,
        url=post["url"],
        fields=post["fields"],
        expires_at=upload.upload_expires_at,
    )


@router.post(
    "/{upload_id}/complete",
    status_code=202,
    responses={
        409: {"model": Problem},
        413: {"model": Problem},
        503: {"model": Problem},
    },
)
async def complete_official_list(
    upload_id: UUID, request: Request, session: DbSession, permissions: Permissions
) -> OfficialListReport:
    """Submit an uploaded object for background validation and reconciliation."""
    upload = await locked_upload(session, upload_id)
    if upload is None or upload.owner_id != permissions.user_id:
        raise ProblemError(NOT_FOUND)
    if upload.status == ListStatus.EXPIRED:
        raise ProblemError(UPLOAD_EXPIRED)
    if upload.status != ListStatus.PENDING:
        return OfficialListReport.model_validate(upload)
    settings: Settings = request.app.state.settings
    if upload.upload_expires_at <= clock.now():
        raise ProblemError(UPLOAD_EXPIRED)
    try:
        size, upload.etag = await storage_io(
            _storage(settings).object_metadata, upload.source_key
        )
    except ClientError as error:
        if error.response["ResponseMetadata"]["HTTPStatusCode"] == HTTPStatus.NOT_FOUND:
            raise ProblemError(SOURCE_MISSING) from None
        raise ProblemError(UNAVAILABLE) from None
    _check_size(size, settings)
    upload.submitted_id = await session.scalar(select(func.uuidv7()))
    upload.status = ListStatus.PROCESSING
    await audit_official_list(session, upload)
    add_message(session, PROCESS_OFFICIAL_LIST, {"upload_id": str(upload.id)})
    return OfficialListReport.model_validate(upload)


@router.get("/{upload_id}")
async def get_official_list(upload_id: UUID, session: DbSession) -> OfficialListReport:
    """Read the import report without exposing addresses, digests or the source."""
    upload = await session.get(OfficialListUpload, upload_id)
    if upload is None:
        raise ProblemError(NOT_FOUND)
    return OfficialListReport.model_validate(upload)
