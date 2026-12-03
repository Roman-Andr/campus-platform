"""Durable daily and monthly quota counters."""

from datetime import date
from uuid import UUID

from sqlalchemy import BigInteger, CheckConstraint, ForeignKey, text
from sqlalchemy.orm import Mapped, mapped_column

from campus.core.db import Base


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
