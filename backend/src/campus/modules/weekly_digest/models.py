"""Weekly delivery receipts and the objects selected for the recipient."""

from datetime import date, datetime
from uuid import UUID

from sqlalchemy import ARRAY, ForeignKey, UniqueConstraint, Uuid
from sqlalchemy.orm import Mapped, mapped_column

from campus.core.db import Entity


class WeeklyDigest(Entity):
    __tablename__ = "weekly_digest"
    __table_args__ = (UniqueConstraint("user_id", "week_start"),)

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE")
    )
    week_start: Mapped[date]
    selection_at: Mapped[datetime]
    event_ids: Mapped[list[UUID]] = mapped_column(ARRAY(Uuid))
    purchase_ids: Mapped[list[UUID]] = mapped_column(ARRAY(Uuid))
    topic_ids: Mapped[list[UUID]] = mapped_column(ARRAY(Uuid))
    email_queued: Mapped[bool]
