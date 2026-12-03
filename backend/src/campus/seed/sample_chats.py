"""Write chat snapshots without emitting realtime or notification events."""

from collections.abc import Sequence
from datetime import datetime, timedelta
from itertools import batched, pairwise
from uuid import UUID, uuid7

from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Settings
from campus.modules import chat, realtime
from campus.seed.sample_accounts import Account
from campus.seed.sample_options import SampleOptions
from campus.seed.sample_rows import Rows

MESSAGE_BATCH_SIZE = 1_000


def add_chat(  # noqa: PLR0913 - snapshot fields
    rows: Rows,
    members: Sequence[UUID],
    created_at: datetime,
    *,
    kind: str = chat.PERSONAL_KIND,
    listing_id: UUID | None = None,
    messages: int = 0,
) -> UUID:
    chat_id = uuid7()
    low, high = sorted(members) if kind == chat.PERSONAL_KIND else (None, None)
    rows.add(
        chat.Chat,
        id=chat_id,
        kind=kind,
        user_low_id=low,
        user_high_id=high,
        listing_id=listing_id,
        last_sequence=messages,
        created_at=created_at,
    )
    for user_id in members:
        rows.add(
            chat.ChatMember, chat_id=chat_id, user_id=user_id, joined_at=created_at
        )
        rows.add(
            realtime.ChannelGrant,
            channel=realtime.chat_channel(chat_id).name,
            user_id=user_id,
        )
    return chat_id


def archived_message_time(settings: Settings, now: datetime) -> datetime:
    return now - settings.chat_message_archive_after - timedelta(days=1)


async def create_chats(
    session: AsyncSession,
    accounts: list[Account],
    options: SampleOptions,
    settings: Settings,
    now: datetime,
) -> None:
    archive_count = max(
        1,
        min(
            options.messages_per_chat - 1,
            round(options.messages_per_chat * options.archive_percent / 100),
        ),
    )
    old = archived_message_time(settings, now)
    recent = now - settings.chat_message_archive_after / 4
    # Each unordered pair is unique. Keep the separate blocked pair out of
    # these dialogs. A restrictive contact policy can be set after a dialog.
    pairs = pairwise([*accounts[1:], accounts[0]])
    for batch in batched(
        pairs, max(1, MESSAGE_BATCH_SIZE // options.messages_per_chat), strict=False
    ):
        rows = Rows()
        for left, right in batch:
            members = (left.id, right.id)
            chat_id = add_chat(rows, members, old, messages=options.messages_per_chat)
            for sequence in range(1, options.messages_per_chat + 1):
                archived = sequence <= archive_count
                created_at = old if archived else recent
                sender_id = members[sequence % len(members)]
                body = f"Synthetic campus conversation, message {sequence}."
                identifier, client_id = uuid7(), uuid7()
                rows.add(
                    chat.ChatMessageArchive if archived else chat.ChatMessage,
                    id=identifier,
                    chat_id=chat_id,
                    client_id=client_id,
                    sequence=sequence,
                    sender_id=sender_id,
                    text=body,
                    created_at=created_at,
                )
                text_hash = chat.content_hash(body)
                rows.add(
                    chat.ChatMessageDedup,
                    chat_id=chat_id,
                    client_id=client_id,
                    sender_id=sender_id,
                    sequence=sequence,
                    message_id=identifier,
                    message_created_at=created_at,
                    content_hash=text_hash,
                    content_fingerprint=chat.body_fingerprint(text_hash, None, ()),
                    created_at=created_at,
                )
        await rows.flush(session)
