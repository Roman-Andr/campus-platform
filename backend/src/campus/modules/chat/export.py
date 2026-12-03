"""Export only messages authored by the account owner."""

from uuid import UUID

from pydantic import BaseModel, ConfigDict
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.data_export import register_export_section
from campus.core.web import Instant
from campus.modules.chat.models import ChatMessageHistory


class MessageRecord(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    chat_id: UUID
    sequence: int
    text: str
    reply_to_id: UUID | None
    version: int
    created_at: Instant


@register_export_section("messages", list[MessageRecord])
async def export_messages(session: AsyncSession, user_id: UUID) -> list[MessageRecord]:
    rows = await session.scalars(
        select(ChatMessageHistory)
        .where(
            ChatMessageHistory.sender_id == user_id,
            ChatMessageHistory.deleted_at.is_(None),
        )
        .order_by(ChatMessageHistory.created_at, ChatMessageHistory.id)
    )
    return [MessageRecord.model_validate(row) for row in rows]
