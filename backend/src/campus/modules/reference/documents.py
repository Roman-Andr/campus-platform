"""Administrator-only management of immutable document versions."""

from uuid import UUID

from botocore.exceptions import BotoCoreError, ClientError
from fastapi import Depends, Request, Response
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import and_, delete, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.audit import record_action
from campus.core.config import Settings
from campus.core.i18n import N_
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
from campus.modules.ai import policy_row
from campus.modules.identity import Permissions, Role, require_roles
from campus.modules.publications import clean
from campus.modules.reference.extraction import (
    UnreadableDocumentError,
    extract,
    fragments,
)
from campus.modules.reference.models import (
    ReferenceDocument,
    ReferenceFragment,
    ReferenceUpload,
)

TOO_LARGE = ProblemType(
    "reference_file_too_large", 413, N_("The document is too large.")
)
INVALID_FILE = ProblemType(
    "reference_invalid_file",
    415,
    N_("Upload a readable PDF, DOCX or UTF-8 text document."),
)
UPLOAD_MISSING = ProblemType(
    "reference_upload_missing",
    409,
    N_("The upload is missing, expired or has changed."),
)
STORAGE_UNAVAILABLE = ProblemType(
    "reference_storage_unavailable",
    503,
    N_("Document storage is temporarily unavailable."),
)

router = api_router(
    prefix="/reference-documents",
    tags=["Panel reference"],
    dependencies=[Depends(require_roles(Role.ADMINISTRATOR))],
    responses={404: {"model": Problem}, 503: {"model": Problem}},
)


class ReferenceUploadInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    document_id: UUID | None = None
    title: str
    size: int = Field(gt=0)


class ReferenceUploadForm(BaseModel):
    upload_id: UUID
    url: str
    fields: dict[str, str]
    expires_at: Instant


class ReferenceDocumentOutput(BaseModel):
    id: UUID
    title: str
    version: int
    media_type: str
    fragments: int
    embedded: int


class ReferenceDocumentsOutput(BaseModel):
    items: list[ReferenceDocumentOutput]
    embeddings_enabled: bool


def _size(size: int, settings: Settings) -> None:
    if size < 1:
        raise ProblemError(INVALID_FILE)
    if size > settings.reference_max_bytes:
        raise ProblemError(TOO_LARGE)


async def _active_document(
    session: AsyncSession, document_id: UUID, *, lock: bool = False
) -> ReferenceDocument:
    document = await session.get(ReferenceDocument, document_id, with_for_update=lock)
    if document is None or document.deleted:
        raise ProblemError(NOT_FOUND)
    return document


@router.get("")
async def list_reference_documents(
    session: DbSession, request: Request, response: Response
) -> ReferenceDocumentsOutput:
    settings: Settings = request.app.state.settings
    response.headers["Cache-Control"] = "private, no-store"
    rows = await session.execute(
        select(
            ReferenceDocument.id,
            ReferenceUpload.title,
            ReferenceUpload.version,
            ReferenceUpload.media_type,
            func.count(ReferenceFragment.id).label("fragments"),
            func.count(ReferenceFragment.id)
            .filter(
                ReferenceFragment.embedding_model == settings.ai_embedding_model.strip()
            )
            .label("embedded"),
        )
        .join(
            ReferenceUpload,
            and_(
                ReferenceUpload.document_id == ReferenceDocument.id,
                ReferenceUpload.version == ReferenceDocument.current_version,
            ),
        )
        .outerjoin(ReferenceFragment, ReferenceFragment.upload_id == ReferenceUpload.id)
        .where(~ReferenceDocument.deleted)
        .group_by(ReferenceDocument.id, ReferenceUpload.id)
        .order_by(ReferenceUpload.title, ReferenceDocument.id)
    )
    return ReferenceDocumentsOutput(
        items=[ReferenceDocumentOutput.model_validate(row._mapping) for row in rows],
        embeddings_enabled=bool(
            settings.ai_model.strip()
            and settings.ai_embedding_model.strip()
            and (await policy_row(session)).enabled
        ),
    )


@router.post("", status_code=201, responses={413: {"model": Problem}})
async def start_reference_upload(
    session: DbSession, actor: Permissions, data: ReferenceUploadInput, request: Request
) -> ReferenceUploadForm:
    settings: Settings = request.app.state.settings
    _size(data.size, settings)
    title = clean(data.title, settings.listing_title_max_length, required=True)
    if data.document_id is None:
        document = ReferenceDocument()
        session.add(document)
        await session.flush()
    else:
        document = await _active_document(session, data.document_id, lock=True)
    upload = ReferenceUpload(
        document_id=document.id,
        uploader_id=actor.user_id,
        title=title,
        expires_at=clock.now() + settings.reference_upload_ttl,
    )
    session.add(upload)
    await session.flush()
    try:
        form = await storage_io(
            Storage(settings).upload_form,
            upload.staging_key,
            settings.reference_max_bytes,
            settings.reference_upload_ttl,
        )
    except RuntimeError, BotoCoreError, ClientError:
        raise ProblemError(STORAGE_UNAVAILABLE) from None
    return ReferenceUploadForm(
        upload_id=upload.id,
        url=form["url"],
        fields=form["fields"],
        expires_at=upload.expires_at,
    )


async def _read_upload(settings: Settings, upload: ReferenceUpload) -> tuple[str, str]:
    try:
        storage = Storage(settings)
        size, etag = await storage_io(storage.object_metadata, upload.staging_key)
        _size(size, settings)
        data = await storage_io(
            storage.read_version, upload.staging_key, etag, settings.reference_max_bytes
        )
        _size(len(data), settings)
        media_type, content = await storage_io(
            extract,
            data,
            settings.reference_max_extracted_chars,
            settings.reference_max_expanded_bytes,
        )
        await storage_io(
            storage.write_reference_document, upload.source_key, data, media_type
        )
    except UnreadableDocumentError:
        raise ProblemError(INVALID_FILE) from None
    except ClientError as error:
        status = error.response.get("ResponseMetadata", {}).get("HTTPStatusCode")
        raise ProblemError(
            UPLOAD_MISSING if status in (404, 412) else STORAGE_UNAVAILABLE
        ) from None
    except RuntimeError, BotoCoreError:
        raise ProblemError(STORAGE_UNAVAILABLE) from None
    return media_type, content


@router.post(
    "/uploads/{upload_id}/complete",
    status_code=204,
    responses={
        409: {"model": Problem},
        413: {"model": Problem},
        415: {"model": Problem},
    },
)
async def complete_reference_upload(
    upload_id: UUID, session: DbSession, actor: Permissions, request: Request
) -> None:
    settings: Settings = request.app.state.settings
    upload = await session.get(ReferenceUpload, upload_id)
    if upload is None or upload.uploader_id != actor.user_id:
        raise ProblemError(NOT_FOUND)
    document = await _active_document(session, upload.document_id, lock=True)
    upload = await session.get(ReferenceUpload, upload_id, populate_existing=True)
    if upload is None:
        raise ProblemError(NOT_FOUND)
    if upload.version is not None:
        return
    if upload.expires_at <= clock.now():
        raise ProblemError(UPLOAD_MISSING)
    upload.media_type, content = await _read_upload(settings, upload)
    if document.current_version:
        old_uploads = select(ReferenceUpload.id).where(
            ReferenceUpload.document_id == document.id
        )
        await session.execute(
            delete(ReferenceFragment).where(
                ReferenceFragment.upload_id.in_(old_uploads)
            )
        )
    document.current_version += 1
    upload.version = document.current_version
    session.add_all(
        ReferenceFragment(upload_id=upload.id, position=position, text=text)
        for position, text in enumerate(
            fragments(
                content,
                settings.reference_chunk_chars,
                settings.reference_chunk_overlap,
            )
        )
    )
    await record_action(
        session,
        actor_id=actor.user_id,
        action="reference.document.publish",
        object_type="reference_document",
        object_id=document.id,
        after={"version": upload.version},
    )


@router.delete("/{document_id}", status_code=204)
async def delete_reference_document(
    document_id: UUID, session: DbSession, actor: Permissions
) -> None:
    document = await _active_document(session, document_id, lock=True)
    document.deleted = True
    await session.execute(
        delete(ReferenceFragment).where(
            ReferenceFragment.upload_id.in_(
                select(ReferenceUpload.id).where(
                    ReferenceUpload.document_id == document.id
                )
            )
        )
    )
    await record_action(
        session,
        actor_id=actor.user_id,
        action="reference.document.delete",
        object_type="reference_document",
        object_id=document.id,
    )
