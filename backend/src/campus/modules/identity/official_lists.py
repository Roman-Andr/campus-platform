"""Temporary official lists, keyed address digests and automatic proofs."""

import csv
import hmac
from collections import defaultdict
from dataclasses import dataclass, field
from datetime import datetime
from enum import StrEnum
from io import StringIO
from uuid import UUID

from botocore.exceptions import ClientError
from pydantic import validate_email
from pydantic_core import PydanticCustomError
from sqlalchemy import (
    CheckConstraint,
    ForeignKey,
    Index,
    LargeBinary,
    String,
    delete,
    insert,
    select,
    text,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import Mapped, mapped_column

from campus.core import clock
from campus.core.audit import record_action
from campus.core.config import Settings, encryption_key, get_settings
from campus.core.db import Base, Entity
from campus.core.deadlines import deadline_handlers, schedule_deadline
from campus.core.jobs import JobInfo
from campus.core.outbox import add_message, outbox_handlers
from campus.core.storage import Storage, storage_io
from campus.modules.identity.affiliations import (
    AffiliationState,
    AreaKind,
    ConfirmationChannel,
    confirm_affiliation,
    replace_affiliation_claims,
    user_affiliations,
)
from campus.modules.identity.models import User, UserEmail
from campus.modules.university import AccountType, Dormitory, EmailDomain, Faculty

PROCESS = "identity.official_list.process"
DELETE_SOURCE = "identity.official_list.delete_source"
EXPIRE = "identity.official_list.expire"
ACTIVE_ACCOUNTS = (AccountType.STUDENT, AccountType.EMPLOYEE)


class ListStatus(StrEnum):
    PENDING = "pending"
    PROCESSING = "processing"
    COMPLETED = "completed"
    REJECTED = "rejected"
    SUPERSEDED = "superseded"
    EXPIRED = "expired"


class ListFailure(StrEnum):
    INVALID_CSV = "invalid_csv"
    INVALID_SIZE = "invalid_size"
    SOURCE_CHANGED = "source_changed"
    PROCESSING_FAILED = "processing_failed"


class RowFailure(StrEnum):
    INVALID_ROW = "invalid_row"
    WRONG_AREA = "wrong_area"
    INVALID_ADDRESS = "invalid_address"
    NON_CORPORATE = "non_corporate"
    DUPLICATE = "duplicate"
    OTHER_AREA = "other_area"


class OfficialListUpload(Entity):
    __tablename__ = "identity_official_list_upload"
    __table_args__ = (
        CheckConstraint(
            "(kind = 'dormitory' AND dormitory_id IS NOT NULL AND faculty_id IS NULL)"
            " OR (kind = 'faculty' AND faculty_id IS NOT NULL"
            " AND dormitory_id IS NULL)",
            name="area",
        ),
        CheckConstraint(
            "status IN ('pending', 'processing', 'completed', 'rejected',"
            " 'superseded', 'expired')",
            name="status",
        ),
    )

    owner_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("identity_user.id", ondelete="SET NULL")
    )
    kind: Mapped[str] = mapped_column(String(9))
    dormitory_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("university_dormitory.id", ondelete="RESTRICT"), index=True
    )
    faculty_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("university_faculty.id", ondelete="RESTRICT"), index=True
    )
    status: Mapped[str] = mapped_column(String(12), default=ListStatus.PENDING)
    upload_expires_at: Mapped[datetime]
    submitted_id: Mapped[UUID | None]
    etag: Mapped[str | None] = mapped_column(String(128))
    failure: Mapped[str | None] = mapped_column(String(24))
    matched: Mapped[int] = mapped_column(default=0)
    confirmed: Mapped[int] = mapped_column(default=0)
    not_found: Mapped[int] = mapped_column(default=0)
    error_count: Mapped[int] = mapped_column(default=0)
    errors: Mapped[list[dict[str, int | str]]] = mapped_column(JSONB, default=list)

    @property
    def area_id(self) -> UUID:
        area_id = self.dormitory_id or self.faculty_id
        assert area_id is not None  # noqa: S101 - area constraint
        return area_id

    @property
    def source_key(self) -> str:
        return f"official-affiliations/{self.id}"


class OfficialListEntry(Base):
    __tablename__ = "identity_official_list_entry"
    __table_args__ = (
        Index("ix_identity_official_list_entry_upload_id", "upload_id"),
        Index("ix_identity_official_list_entry_address_hash", "address_hash"),
    )

    kind: Mapped[str] = mapped_column(String(9), primary_key=True)
    address_hash: Mapped[bytes] = mapped_column(LargeBinary(32), primary_key=True)
    upload_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_official_list_upload.id", ondelete="CASCADE")
    )


@dataclass
class ParsedList:
    entries: dict[bytes, int] = field(default_factory=dict)
    errors: list[dict[str, int | str]] = field(default_factory=list)
    error_count: int = 0

    def reject(self, row: int, code: RowFailure, limit: int) -> None:
        self.error_count += 1
        if len(self.errors) < limit:
            self.errors.append({"row": row, "code": code})


class InvalidListError(ValueError):
    """CSV has no valid header or the file cannot be read as text."""


def address_hash(secret: bytes, email: str) -> bytes:
    return hmac.digest(secret, email.lower().encode(), "sha256")


def parse_list(
    raw: bytes, area_id: UUID, domains: set[str], secret: bytes, error_limit: int
) -> ParsedList:
    """Store only digests and row numbers; email addresses never leave parsing."""
    try:
        lines = StringIO(raw.decode("utf-8-sig"), newline=None)
        header = next(csv.reader([next(lines)], strict=True))
    except UnicodeDecodeError, StopIteration, csv.Error:
        raise InvalidListError from None
    if header != ["email", "area_id"] or b"\x00" in raw:
        raise InvalidListError
    parsed = ParsedList()
    for number, line in enumerate(lines, start=2):
        if not line.strip():
            continue
        try:
            _parse_row(line, area_id, domains, secret, parsed, number)
        except ValueError as error:
            parsed.reject(number, RowFailure(str(error)), error_limit)
    return parsed


def _parse_row(  # noqa: PLR0913, PLR0917 - CSV context
    line: str,
    area_id: UUID,
    domains: set[str],
    secret: bytes,
    parsed: ParsedList,
    number: int,
) -> None:
    try:
        email, area = next(csv.reader([line], strict=True))
    except csv.Error, ValueError:
        raise ValueError(RowFailure.INVALID_ROW) from None
    if area.strip().lower() != str(area_id):
        raise ValueError(RowFailure.WRONG_AREA)
    try:
        _, email = validate_email(email.strip())
    except PydanticCustomError:
        raise ValueError(RowFailure.INVALID_ADDRESS) from None
    if email.rpartition("@")[2].lower() not in domains:
        raise ValueError(RowFailure.NON_CORPORATE)
    digest = address_hash(secret, email)
    if digest in parsed.entries:
        raise ValueError(RowFailure.DUPLICATE)
    parsed.entries[digest] = number


async def lock_official_lists(
    session: AsyncSession, *, exclusive: bool = False
) -> None:
    """Order verified-address commits against publication and reconciliation."""
    lock = "pg_advisory_xact_lock" if exclusive else "pg_advisory_xact_lock_shared"
    await session.execute(text(f"SELECT {lock}(hashtextextended('official-lists', 0))"))


async def confirm_from_address(
    session: AsyncSession, user: User, email: str, settings: Settings
) -> None:
    secret = settings.affiliation_list_secret
    if secret is None or user.account_type not in ACTIVE_ACCOUNTS:
        return
    digest = address_hash(encryption_key(secret), email)
    lists = list(
        await session.scalars(
            select(OfficialListUpload)
            .join(
                OfficialListEntry, OfficialListEntry.upload_id == OfficialListUpload.id
            )
            .where(OfficialListEntry.address_hash == digest)
            .order_by(OfficialListUpload.kind)
        )
    )
    areas = [(upload, await list_area(session, upload)) for upload in lists]
    if user.city_id is None and len({area.city_id for _, area in areas}) > 1:
        return
    for upload, area in areas:
        await _apply_proof(session, user, upload, area.city_id, settings)


async def list_area(
    session: AsyncSession, upload: OfficialListUpload
) -> Dormitory | Faculty:
    area = (
        await session.get(Dormitory, upload.area_id)
        if upload.kind == AreaKind.DORMITORY
        else await session.get(Faculty, upload.area_id)
    )
    assert area is not None  # noqa: S101 - constrained by foreign keys
    return area


async def _apply_proof(
    session: AsyncSession,
    user: User,
    upload: OfficialListUpload,
    city_id: UUID,
    settings: Settings,
) -> bool:
    if user.account_type not in ACTIVE_ACCOUNTS or user.city_id not in (None, city_id):
        return False
    kind, area_id = AreaKind(upload.kind), upload.area_id
    row = next(
        (row for row in await user_affiliations(session, user.id) if row.kind == kind),
        None,
    )
    # An open revocation can only be undone through an appeal.
    if row is not None and row.effective_state() == AffiliationState.REVOKED:
        return False
    user.city_id = city_id
    if kind == AreaKind.DORMITORY:
        user.dormitory_id = area_id
    else:
        user.faculty_id = area_id
    await replace_affiliation_claims(session, user, {kind: area_id})
    row = next(
        row for row in await user_affiliations(session, user.id) if row.kind == kind
    )
    await confirm_affiliation(
        session,
        user_id=user.id,
        claim_id=row.id,
        channel=ConfirmationChannel.LIST,
        actor_id=upload.owner_id,
        settings=settings,
    )
    return True


async def locked_upload(
    session: AsyncSession, upload_id: UUID
) -> OfficialListUpload | None:
    return await session.get(OfficialListUpload, upload_id, with_for_update=True)


async def _publish(
    session: AsyncSession,
    upload: OfficialListUpload,
    parsed: ParsedList,
    settings: Settings,
    secret: bytes,
) -> None:
    await lock_official_lists(session, exclusive=True)
    column = (
        OfficialListUpload.dormitory_id
        if upload.kind == AreaKind.DORMITORY
        else OfficialListUpload.faculty_id
    )
    same_area = column == upload.area_id
    assert upload.submitted_id is not None  # noqa: S101 - assigned on submission
    newer = await session.scalar(
        select(OfficialListUpload.id)
        .where(
            same_area,
            OfficialListUpload.status == ListStatus.COMPLETED,
            OfficialListUpload.submitted_id > upload.submitted_id,
        )
        .limit(1)
    )
    if newer is not None:
        upload.status = ListStatus.SUPERSEDED
        return
    other_entries = await session.scalars(
        select(OfficialListEntry.address_hash)
        .join(OfficialListUpload, OfficialListUpload.id == OfficialListEntry.upload_id)
        .where(OfficialListEntry.kind == upload.kind, column != upload.area_id)
    )
    for digest in other_entries:
        if (row := parsed.entries.pop(digest, None)) is not None:
            parsed.reject(
                row, RowFailure.OTHER_AREA, settings.affiliation_list_error_limit
            )
    upload.error_count = parsed.error_count
    upload.errors = sorted(parsed.errors, key=lambda error: int(error["row"]))
    if not parsed.entries and parsed.error_count:
        upload.status, upload.failure = ListStatus.REJECTED, ListFailure.INVALID_CSV
        return
    await session.execute(
        delete(OfficialListEntry).where(
            OfficialListEntry.upload_id.in_(
                select(OfficialListUpload.id).where(same_area)
            )
        )
    )
    if parsed.entries:
        await session.execute(
            insert(OfficialListEntry),
            [
                {"kind": upload.kind, "address_hash": digest, "upload_id": upload.id}
                for digest in parsed.entries
            ],
        )
    await _reconcile(session, upload, parsed, settings, secret)
    upload.status = ListStatus.COMPLETED


async def _reconcile(
    session: AsyncSession,
    upload: OfficialListUpload,
    parsed: ParsedList,
    settings: Settings,
    secret: bytes,
) -> None:
    if not parsed.entries:
        return
    matches: dict[UUID, set[bytes]] = defaultdict(set)
    addresses = await session.stream(
        select(UserEmail.user_id, UserEmail.email)
        .where(UserEmail.kind == "corporate")
        .execution_options(yield_per=settings.job_batch_size)
    )
    async for user_id, email in addresses:
        digest = address_hash(secret, email)
        if digest in parsed.entries:
            matches[user_id].add(digest)
    area = await list_area(session, upload)
    for user_id, digests in sorted(matches.items()):
        user = await session.get(
            User, user_id, with_for_update=True, populate_existing=True
        )
        if user is None:
            continue
        current = await session.scalars(
            select(UserEmail.email).where(
                UserEmail.user_id == user_id, UserEmail.kind == "corporate"
            )
        )
        count = len(
            digests.intersection(address_hash(secret, email) for email in current)
        )
        upload.matched += count
        if count and await _apply_proof(session, user, upload, area.city_id, settings):
            upload.confirmed += count
    upload.not_found = len(parsed.entries) - upload.matched


async def _import(
    session: AsyncSession, upload: OfficialListUpload, settings: Settings
) -> None:
    if settings.affiliation_list_secret is None or upload.etag is None:
        upload.status, upload.failure = (
            ListStatus.REJECTED,
            ListFailure.PROCESSING_FAILED,
        )
        return
    secret = encryption_key(settings.affiliation_list_secret)
    try:
        data = await storage_io(
            Storage(settings).read_version,
            upload.source_key,
            upload.etag,
            settings.affiliation_list_max_bytes,
        )
    except ClientError as error:
        if error.response["ResponseMetadata"]["HTTPStatusCode"] not in {404, 412}:
            raise
        upload.status, upload.failure = ListStatus.REJECTED, ListFailure.SOURCE_CHANGED
        return
    if not data or len(data) > settings.affiliation_list_max_bytes:
        upload.status, upload.failure = ListStatus.REJECTED, ListFailure.INVALID_SIZE
        return
    domains = set(
        await session.scalars(select(EmailDomain.domain).where(EmailDomain.active))
    )
    try:
        parsed = await storage_io(
            parse_list,
            data,
            upload.area_id,
            domains,
            secret,
            settings.affiliation_list_error_limit,
        )
    except InvalidListError:
        upload.status, upload.failure = ListStatus.REJECTED, ListFailure.INVALID_CSV
        return
    await _publish(session, upload, parsed, settings, secret)


@outbox_handlers.register(PROCESS)
async def process_official_list(session: AsyncSession, job: JobInfo) -> None:
    upload = await locked_upload(session, UUID(job.payload["upload_id"]))
    if upload is None or upload.status != ListStatus.PROCESSING:
        return
    await _import(session, upload, get_settings())
    upload.etag = None
    add_message(session, DELETE_SOURCE, job.payload)


@outbox_handlers.register(DELETE_SOURCE)
async def delete_official_list_source(session: AsyncSession, job: JobInfo) -> None:
    upload = await session.get(OfficialListUpload, UUID(job.payload["upload_id"]))
    if upload is not None:
        await storage_io(Storage(get_settings()).delete, upload.source_key)


@deadline_handlers.register(EXPIRE)
async def expire_official_list_source(session: AsyncSession, job: JobInfo) -> None:
    upload = await locked_upload(session, UUID(job.payload["upload_id"]))
    if upload is None:
        return
    settings = get_settings()
    if upload.status == ListStatus.PROCESSING:
        cutoff = upload.upload_expires_at + settings.affiliation_list_processing_ttl
        if clock.now() < cutoff:
            await schedule_deadline(session, EXPIRE, cutoff, job.payload)
            return
        upload.status, upload.failure = (
            ListStatus.REJECTED,
            ListFailure.PROCESSING_FAILED,
        )
        upload.etag = None
    elif upload.status == ListStatus.PENDING:
        upload.status = ListStatus.EXPIRED
    await storage_io(Storage(settings).delete, upload.source_key)


async def audit_official_list(
    session: AsyncSession, upload: OfficialListUpload
) -> None:
    await record_action(
        session,
        actor_id=upload.owner_id,
        action="identity.official_list.uploaded",
        object_type="official_list",
        object_id=upload.id,
        details={"kind": upload.kind, "area_id": upload.area_id},
    )
