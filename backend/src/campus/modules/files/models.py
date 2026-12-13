"""Reusable private file metadata; object bytes live only in S3."""

from datetime import datetime
from uuid import UUID

from sqlalchemy import CheckConstraint, ForeignKey, Index, String, text
from sqlalchemy.orm import Mapped, mapped_column

from campus.core.db import Entity

ASSISTANT_PHOTO = "assistant_photo"
CHAT_DOCUMENT = "chat_document"
CHAT_VOICE = "chat_voice"


class File(Entity):
    __tablename__ = "file"
    __table_args__ = (
        CheckConstraint(
            "status IN ('pending','processing','ready','rejected')", name="status"
        ),
        CheckConstraint("size >= 0", name="size"),
        CheckConstraint("position IS NULL OR position >= 0", name="position"),
        CheckConstraint("(listing_id IS NULL) = (position IS NULL)", name="attachment"),
        CheckConstraint(
            "num_nonnulls(listing_id, profile_user_id, chat_id, dispute_id, "
            "page_id, publication_id) <= 1",
            name="single_owner",
        ),
        CheckConstraint(
            "(dispute_id IS NOT NULL) = (purpose = 'dispute_photo')",
            name="dispute_attachment",
        ),
        CheckConstraint(
            "(message_id IS NULL) = (message_position IS NULL)",
            name="message_attachment",
        ),
        CheckConstraint(
            "message_id IS NULL OR chat_id IS NOT NULL", name="message_in_chat"
        ),
        CheckConstraint(
            "(purpose = 'chat_document' AND chat_id IS NOT NULL "
            "AND document_name IS NOT NULL AND document_media_type IS NOT NULL "
            "AND document_media_type IN ('text/plain', 'application/pdf') "
            "AND size > 0 AND size <= 10485760 "
            "AND document_request_key IS NOT NULL "
            "AND (status <> 'ready' OR document_digest IS NOT NULL)) OR "
            "(purpose <> 'chat_document' AND num_nonnulls(document_name, "
            "document_media_type, document_request_key, document_digest) = 0)",
            name="chat_document_metadata",
        ),
        CheckConstraint(
            "(purpose = 'chat_voice' AND chat_id IS NOT NULL "
            "AND key = ('chat-voice/' || id::text || '/raw.pcm') "
            "AND size BETWEEN 2 AND 1920000 AND size % 2 = 0 "
            "AND voice_request_key IS NOT NULL "
            "AND (voice_digest IS NULL OR voice_digest ~ '^[0-9a-f]{64}$') "
            "AND (status <> 'ready' OR voice_digest IS NOT NULL) "
            "AND (message_id IS NULL OR (message_position = 0 "
            "AND status IN ('ready', 'rejected') AND voice_digest IS NOT NULL))) "
            "OR (purpose <> 'chat_voice' "
            "AND key NOT LIKE 'chat-voice/%' "
            "AND num_nonnulls(voice_request_key, voice_digest) = 0)",
            name="chat_voice_metadata",
        ),
        Index(
            "uq_file_chat_voice_request",
            "owner_id",
            "chat_id",
            "voice_request_key",
            unique=True,
            postgresql_where=text("purpose = 'chat_voice'"),
        ),
        Index(
            "uq_file_chat_voice_message",
            "chat_id",
            "message_id",
            unique=True,
            postgresql_where=text("purpose = 'chat_voice' AND message_id IS NOT NULL"),
        ),
        Index(
            "ix_file_voice_chat_lease",
            "chat_id",
            "upload_expires_at",
            postgresql_where=text("purpose = 'chat_voice' AND message_id IS NULL"),
        ),
        Index(
            "ix_file_voice_owner_lease",
            "owner_id",
            "upload_expires_at",
            postgresql_where=text("purpose = 'chat_voice' AND message_id IS NULL"),
        ),
        Index(
            "uq_file_chat_document_request",
            "owner_id",
            "chat_id",
            "document_request_key",
            unique=True,
            postgresql_where=text("purpose = 'chat_document'"),
        ),
        Index(
            "ix_file_assistant_photo_owner",
            "owner_id",
            "expires_at",
            postgresql_where=text("purpose = 'assistant_photo'"),
        ),
        Index("ix_file_listing_id", "listing_id"),
        Index("ix_file_chat_id", "chat_id"),
        Index(
            "ix_file_message_id",
            "chat_id",
            "message_id",
            "message_position",
            postgresql_where=text("message_id IS NOT NULL"),
        ),
    )
    owner_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    purpose: Mapped[str] = mapped_column(String(32), default="listing_photo")
    key: Mapped[str] = mapped_column(String(200), unique=True)
    status: Mapped[str] = mapped_column(String(16), default="pending")
    size: Mapped[int] = mapped_column(default=0)
    rejection_reason: Mapped[str | None] = mapped_column(String(64))
    upload_expires_at: Mapped[datetime]
    expires_at: Mapped[datetime]
    listing_id: Mapped[UUID | None] = mapped_column(ForeignKey("listing.id"))
    position: Mapped[int | None]
    # The user whose profile photo this is; one photo per profile.
    profile_user_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("identity_user.id"), unique=True
    )
    # A photo attached to a chat. Cleanup deletes these objects explicitly;
    # RESTRICT makes a chat deletion impossible while objects still exist.
    chat_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("chat.id", ondelete="RESTRICT")
    )
    # Set when a chat photo is attached to a message. No FK: messages are
    # partitioned; the chat id and cleanup job keep the row reachable.
    message_id: Mapped[UUID | None]
    message_position: Mapped[int | None]
    # Like chat photos, evidence keeps its processed objects while attached.
    dispute_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("moderation_dispute.id", ondelete="RESTRICT"), index=True
    )
    page_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("community_page.id"), unique=True
    )
    publication_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("publication.id"), index=True
    )
    document_name: Mapped[str | None] = mapped_column(String(180))
    document_media_type: Mapped[str | None] = mapped_column(String(32))
    document_request_key: Mapped[UUID | None]
    document_digest: Mapped[str | None] = mapped_column(String(64))
    voice_request_key: Mapped[UUID | None]
    voice_digest: Mapped[str | None] = mapped_column(String(64))
