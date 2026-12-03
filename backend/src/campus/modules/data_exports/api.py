"""Owner-only export request, history and download link endpoints."""

from uuid import UUID

from fastapi import Request, Response
from pydantic import BaseModel, ConfigDict
from sqlalchemy import select

from campus.core.config import Settings
from campus.core.web import (
    CurrentUser,
    DbSession,
    Instant,
    Page,
    PageQuery,
    Problem,
    ProblemError,
    api_router,
    paginate,
    request_locale,
)
from campus.core.web.problems import NOT_FOUND
from campus.modules.data_exports.models import DataExport, ExportStatus
from campus.modules.data_exports.service import request_export
from campus.modules.files import File, sign_data_archive

router = api_router(prefix="/me/data-exports", tags=["Data exports"])
_PRIVATE = "private, no-store"


class DataExportOutput(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    status: ExportStatus
    created_at: Instant
    expires_at: Instant | None


class DataExportDownload(BaseModel):
    url: str


@router.post("", status_code=202)
async def export_my_data(
    request: Request, response: Response, session: DbSession, principal: CurrentUser
) -> DataExportOutput:
    """Start a new export or return the one already being prepared."""
    response.headers["Cache-Control"] = _PRIVATE
    export = await request_export(session, principal.user_id, request_locale(request))
    return DataExportOutput.model_validate(export)


@router.get("")
async def list_my_data_exports(
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    page: PageQuery,
) -> Page[DataExportOutput]:
    """List the signed-in user's export requests, newest first."""
    response.headers["Cache-Control"] = _PRIVATE
    query = (
        select(DataExport)
        .where(DataExport.owner_id == principal.user_id)
        .order_by(DataExport.created_at.desc(), DataExport.id.desc())
    )
    return await paginate(
        session,
        query,
        page,
        DataExportOutput,
        settings=request.app.state.settings,
        context=str(principal.user_id),
    )


@router.get("/{export_id}/download", responses={404: {"model": Problem}})
async def download_my_data_export(
    export_id: UUID,
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
) -> DataExportDownload:
    """Issue a private signed download URL for a ready, unexpired archive."""
    file = await session.scalar(
        select(File)
        .join(DataExport, DataExport.file_id == File.id)
        .where(DataExport.id == export_id, DataExport.owner_id == principal.user_id)
    )
    if file is None:
        raise ProblemError(NOT_FOUND)
    settings: Settings = request.app.state.settings
    url = await sign_data_archive(file, settings)
    if url is None:
        raise ProblemError(NOT_FOUND)
    response.headers["Cache-Control"] = _PRIVATE
    return DataExportDownload(url=url)
