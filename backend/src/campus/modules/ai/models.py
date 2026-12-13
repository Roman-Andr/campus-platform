"""Durable daily and monthly quota counters."""

from datetime import date, datetime
from enum import StrEnum
from typing import Any
from uuid import UUID

from sqlalchemy import (
    BigInteger,
    CheckConstraint,
    ForeignKey,
    ForeignKeyConstraint,
    Index,
    String,
    Text,
    UniqueConstraint,
    Uuid,
    select,
    text,
)
from sqlalchemy.dialects.postgresql import ARRAY, JSONB
from sqlalchemy.orm import Mapped, column_property, mapped_column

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


class AssistantConversation(Entity):
    """A named private dialogue or the original default dialogue."""

    __tablename__ = "ai_assistant_conversation"
    __table_args__ = (
        UniqueConstraint("id", "user_id"),
        UniqueConstraint("user_id", "create_key"),
        CheckConstraint(
            "deleted_at IS NULL OR "
            "(NOT is_default AND title IS NULL AND create_key IS NOT NULL)",
            name="empty_tombstone",
        ),
        Index(
            "uq_ai_assistant_conversation_default",
            "user_id",
            unique=True,
            postgresql_where=text("is_default"),
        ),
        Index(
            "ix_ai_assistant_conversation_user_created_id",
            "user_id",
            "created_at",
            "id",
        ),
    )

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE")
    )
    title: Mapped[str | None] = mapped_column(String(120))
    is_default: Mapped[bool]
    create_key: Mapped[UUID | None]
    deleted_at: Mapped[datetime | None]
    branch_key_digest: Mapped[str | None] = mapped_column(String(64))


class AssistantTurn(Entity):
    """One exchange in a single owned private dialogue."""

    __tablename__ = "ai_assistant_turn"
    __table_args__ = (
        UniqueConstraint("conversation_id", "request_key"),
        ForeignKeyConstraint(
            ["conversation_id", "user_id"],
            ["ai_assistant_conversation.id", "ai_assistant_conversation.user_id"],
            name="fk_ai_assistant_turn_conversation_owner",
            ondelete="CASCADE",
        ),
        Index(
            "ix_ai_assistant_turn_conversation_created_id",
            "conversation_id",
            "created_at",
            "id",
        ),
        Index("ix_ai_assistant_turn_created_at", "created_at"),
        Index(
            "ix_ai_assistant_turn_pinned_conversation",
            "conversation_id",
            postgresql_where=text(
                "prompt_pinned_at IS NOT NULL OR answer_pinned_at IS NOT NULL"
            ),
        ),
    )

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE")
    )
    conversation_id: Mapped[UUID]
    request_key: Mapped[UUID | None]
    context_ref: Mapped[dict[str, str] | None] = mapped_column(JSONB(none_as_null=True))
    prompt: Mapped[str] = mapped_column(Text)
    answer: Mapped[str | None] = mapped_column(Text)
    prompt_pinned_at: Mapped[datetime | None]
    answer_pinned_at: Mapped[datetime | None]
    tokens: Mapped[int | None] = mapped_column(BigInteger)
    photo_ids: Mapped[list[UUID]] = mapped_column(ARRAY(Uuid), server_default="{}")
    reused_photo_ids: Mapped[list[UUID]] = mapped_column(
        ARRAY(Uuid), server_default="{}"
    )
    listing_ids: Mapped[list[UUID]] = mapped_column(ARRAY(Uuid), server_default="{}")
    read_calls: Mapped[list[str]] = mapped_column(ARRAY(Text), server_default="{}")

    action_notices: Mapped[list[dict[str, Any]]] = mapped_column(
        JSONB, server_default="[]"
    )


class AssistantBookmark(Entity):
    """The owner's label and pointer; never a copy of dialogue or attachments."""

    __tablename__ = "ai_assistant_bookmark"
    __table_args__ = (
        CheckConstraint("part IN ('prompt', 'answer')", name="valid_part"),
        UniqueConstraint("user_id", "turn_id", "part"),
        Index(
            "ix_ai_assistant_bookmark_user_created_id",
            "user_id",
            "created_at",
            "id",
        ),
        Index("ix_ai_assistant_bookmark_turn_id", "turn_id"),
    )

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE")
    )
    turn_id: Mapped[UUID] = mapped_column(
        ForeignKey("ai_assistant_turn.id", ondelete="CASCADE")
    )
    part: Mapped[str] = mapped_column(String(6))
    label: Mapped[str | None] = mapped_column(String(80))
    conversation_id: Mapped[UUID] = column_property(
        select(AssistantTurn.conversation_id)
        .where(AssistantTurn.id == turn_id)
        .correlate_except(AssistantTurn)
        .scalar_subquery()
    )


class ActionState(StrEnum):
    PROPOSED = "proposed"
    CONFIRMED = "confirmed"
    EXECUTED = "executed"
    FAILED = "failed"
    REJECTED = "rejected"
    EXPIRED = "expired"


class AssistantAction(Entity):
    __tablename__ = "ai_assistant_action"
    __table_args__ = (
        CheckConstraint(
            "state IN ('proposed', 'confirmed', 'executed', "
            "'failed', 'rejected', 'expired')",
            name="valid_state",
        ),
        Index("ix_ai_assistant_action_turn_id", "turn_id"),
        Index("ix_ai_assistant_action_created_at", "created_at"),
    )

    turn_id: Mapped[UUID] = mapped_column(
        ForeignKey("ai_assistant_turn.id", ondelete="CASCADE")
    )
    operation: Mapped[str]
    parameters: Mapped[dict[str, Any]] = mapped_column(JSONB)
    target_id: Mapped[UUID]
    target_label: Mapped[str]
    target_version: Mapped[int | None]
    expires_at: Mapped[datetime]
    state: Mapped[str] = mapped_column(default=ActionState.PROPOSED)
    confirmed_at: Mapped[datetime | None]
    failure: Mapped[dict[str, Any] | None] = mapped_column(JSONB)
    chat_id: Mapped[UUID | None]

    def transition(self, target: ActionState) -> None:
        allowed = {
            ActionState.PROPOSED: {
                ActionState.CONFIRMED,
                ActionState.REJECTED,
                ActionState.EXPIRED,
            },
            ActionState.CONFIRMED: {ActionState.EXECUTED, ActionState.FAILED},
        }
        if target not in allowed.get(ActionState(self.state), set()):
            raise ValueError(
                f"Invalid assistant action transition {self.state} -> {target}"
            )
        self.state = target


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


class RequestCharge(Base):
    """One settled provider request, without user identifiers or content."""

    __tablename__ = "ai_request_charge"
    __table_args__ = (
        CheckConstraint(
            "input_tokens >= 0 AND output_tokens >= 0 AND unallocated_tokens >= 0",
            name="nonnegative",
        ),
    )

    id: Mapped[int] = mapped_column(BigInteger, primary_key=True)
    requested_at: Mapped[datetime] = mapped_column(index=True)
    embedding: Mapped[bool]
    local: Mapped[bool] = mapped_column(server_default=text("false"))
    input_tokens: Mapped[int]
    output_tokens: Mapped[int]
    unallocated_tokens: Mapped[int]
