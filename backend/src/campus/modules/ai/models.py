"""Durable daily and monthly quota counters."""

from datetime import date
from uuid import UUID

from sqlalchemy import (
    BigInteger,
    CheckConstraint,
    ForeignKey,
    Index,
    Text,
    UniqueConstraint,
    Uuid,
    text,
)
from sqlalchemy.dialects.postgresql import ARRAY
from sqlalchemy.orm import Mapped, mapped_column

from campus.core.db import Base, Entity


class DailyUsage(Base):
    __tablename__ = "ai_daily_usage"
    __table_args__ = (
        CheckConstraint(
            "requests >= 0 AND tokens >= 0 AND reserved_tokens >= 0",
            name="nonnegative",
        ),
    )

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), primary_key=True
    )
    day: Mapped[date] = mapped_column(primary_key=True)
    requests: Mapped[int] = mapped_column(server_default=text("0"))
    tokens: Mapped[int] = mapped_column(BigInteger, server_default=text("0"))
    reserved_tokens: Mapped[int] = mapped_column(BigInteger, server_default=text("0"))


class MonthlyUsage(Base):
    __tablename__ = "ai_monthly_usage"
    __table_args__ = (
        CheckConstraint(
            "chat_tokens >= 0 AND embedding_tokens >= 0 AND "
            "chat_reserved >= 0 AND embedding_reserved >= 0",
            name="nonnegative",
        ),
    )

    month: Mapped[date] = mapped_column(primary_key=True)
    chat_tokens: Mapped[int] = mapped_column(BigInteger, server_default=text("0"))
    embedding_tokens: Mapped[int] = mapped_column(BigInteger, server_default=text("0"))
    chat_reserved: Mapped[int] = mapped_column(BigInteger, server_default=text("0"))
    embedding_reserved: Mapped[int] = mapped_column(
        BigInteger, server_default=text("0")
    )
    alerted: Mapped[bool] = mapped_column(server_default=text("false"))


class AssistantTurn(Entity):
    """One exchange in the private dialogue identified by its owner."""

    __tablename__ = "ai_assistant_turn"
    __table_args__ = (
        UniqueConstraint("user_id", "request_key"),
        Index(
            "ix_ai_assistant_turn_user_id_created_at_id", "user_id", "created_at", "id"
        ),
        Index("ix_ai_assistant_turn_created_at", "created_at"),
    )

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE")
    )
    request_key: Mapped[UUID | None]
    prompt: Mapped[str] = mapped_column(Text)
    answer: Mapped[str | None] = mapped_column(Text)
    tokens: Mapped[int | None] = mapped_column(BigInteger)
    listing_ids: Mapped[list[UUID]] = mapped_column(ARRAY(Uuid), server_default="{}")
    read_calls: Mapped[list[str]] = mapped_column(ARRAY(Text), server_default="{}")
