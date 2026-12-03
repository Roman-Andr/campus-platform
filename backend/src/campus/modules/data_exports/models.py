"""Durable export requests and their file references."""

from datetime import datetime
from enum import StrEnum
from uuid import UUID

from sqlalchemy import ForeignKey, Index, String, text
from sqlalchemy.orm import Mapped, mapped_column

from campus.core import clock
from campus.core.config import Locale
from campus.core.jobs import Job

PENDING = "processed_at IS NULL AND failed_at IS NULL"


class ExportStatus(StrEnum):
    PENDING = "pending"
    READY = "ready"
    FAILED = "failed"
    EXPIRED = "expired"


class DataExport(Job):
    __tablename__ = "data_export"
    __table_args__ = (
        Index("ix_data_export_owner_created", "owner_id", "created_at", "id"),
        Index(
            "uq_data_export_owner_pending",
            "owner_id",
            unique=True,
            postgresql_where=text(PENDING),
        ),
        Index("ix_data_export_due", "available_at", postgresql_where=text(PENDING)),
        Index(
            "ix_data_export_expiry",
            "expires_at",
            postgresql_where=text("file_id IS NOT NULL"),
        ),
    )

    owner_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    file_id: Mapped[UUID | None] = mapped_column(ForeignKey("file.id"), unique=True)
    locale: Mapped[Locale] = mapped_column(String(2))
    expires_at: Mapped[datetime | None]

    @property
    def status(self) -> ExportStatus:
        if self.failed_at is not None:
            return ExportStatus.FAILED
        if self.expires_at is None:
            return ExportStatus.PENDING
        if self.expires_at <= clock.now():
            return ExportStatus.EXPIRED
        return ExportStatus.READY
