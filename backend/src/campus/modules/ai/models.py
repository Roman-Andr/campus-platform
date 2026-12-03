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


class AiPolicyRow(Base):
    """One row serializes policy edits with gateway calls."""

    __tablename__ = "ai_policy"
    __table_args__ = (
        CheckConstraint("id = 1", name="singleton"),
        CheckConstraint(
            "daily_requests > 0 AND daily_tokens > 0 AND monthly_tokens > 0 AND "
            "embedding_reserve >= 0 AND embedding_reserve <= monthly_tokens",
            name="valid_quotas",
        ),
    )

    id: Mapped[int] = mapped_column(primary_key=True)
    version: Mapped[int] = mapped_column(server_default=text("0"))
    enabled: Mapped[bool] = mapped_column(server_default=text("true"))
    daily_requests: Mapped[int | None]
    daily_tokens: Mapped[int | None] = mapped_column(BigInteger)
    monthly_tokens: Mapped[int | None] = mapped_column(BigInteger)
    embedding_reserve: Mapped[int | None] = mapped_column(BigInteger)


class ServiceDailyUsage(Base):
    """Charged tokens by UTC day, retained independently of user accounts."""

    __tablename__ = "ai_service_daily_usage"
    __table_args__ = (
        CheckConstraint(
            "chat_tokens >= 0 AND embedding_tokens >= 0", name="nonnegative"
        ),
    )

    day: Mapped[date] = mapped_column(primary_key=True)
    chat_tokens: Mapped[int] = mapped_column(BigInteger, server_default=text("0"))
    embedding_tokens: Mapped[int] = mapped_column(BigInteger, server_default=text("0"))
