"""Chat outbox: publish committed messages and chat activity.

The publication is written in the transaction that stores the change, so a
rollback publishes nothing and a failing Centrifugo is retried with the
outbox id as the idempotency key. Realtime is only a wakeup: clients that
miss a publication fetch the history, the read state or the ephemeral
activity through the API.
"""

from uuid import UUID

import structlog
from sqlalchemy import update
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.jobs import JobInfo
from campus.core.outbox import OutboxMessage, outbox_handlers
from campus.modules.chat.models import Chat
from campus.modules.chat.service import (
    MESSAGE_TOPIC,
    PEER_READ_TOPIC,
    PRESENCE_TOPIC,
    READ_TOPIC,
    personal_peer,
    receipt_allowed,
)
from campus.modules.identity import lock_account_access, serialize_contact_pair
from campus.modules.realtime import (
    chat_channel,
    publish_channel,
    publish_personal,
)


@outbox_handlers.register(MESSAGE_TOPIC)
async def _publish_message(session: AsyncSession, job: JobInfo) -> None:
    """Publish metadata only, also for rows queued before the payload change."""
    payload = {key: value for key, value in job.payload.items() if key != "text"}
    if payload != job.payload:
        await session.execute(
            update(OutboxMessage)
            .where(OutboxMessage.id == job.id)
            .values(payload=payload)
            .execution_options(synchronize_session=False)
        )
    chat_id = UUID(str(payload["chat_id"]))
    publish_started = clock.now().timestamp()
    await publish_channel(chat_channel(chat_id).name, payload, job.id)
    publish_ack = clock.now().timestamp()
    if job.available_at is not None and job.claimed_at is not None:
        structlog.get_logger(__name__).info(
            "chat_delivery_profile",
            client_id=payload["client_id"],
            queued=job.available_at.timestamp(),
            claimed=job.claimed_at.timestamp(),
            publish_started=publish_started,
            publish_ack=publish_ack,
            attempt=job.attempt,
        )


@outbox_handlers.register(READ_TOPIC)
async def _publish_read(_session: AsyncSession, job: JobInfo) -> None:
    """Announce a committed read position to every device of the member.

    The personal channel is user-limited: the marker reaches all active
    sessions of the member who owns the cursor.
    """
    user_id = UUID(str(job.payload["user_id"]))
    await publish_personal(user_id, dict(job.payload), job.id)


@outbox_handlers.register(PEER_READ_TOPIC)
async def _publish_peer_read(session: AsyncSession, job: JobInfo) -> None:
    """Recheck access at delivery because a queued wakeup can be retried."""
    chat_id = UUID(str(job.payload["chat_id"]))
    author_id = UUID(str(job.payload["author_id"]))
    chat = await session.get(Chat, chat_id)
    reader_id = personal_peer(chat, author_id) if chat is not None else None
    if reader_id is None:
        return
    for user_id in sorted((reader_id, author_id)):
        await lock_account_access(session, user_id)
    await serialize_contact_pair(session, reader_id, author_id)
    chat = await session.get(Chat, chat_id, with_for_update=True)
    if chat is not None and await receipt_allowed(session, chat, reader_id, author_id):
        await publish_personal(
            author_id, {"type": PEER_READ_TOPIC, "chat_id": str(chat_id)}, job.id
        )


@outbox_handlers.register(PRESENCE_TOPIC)
async def _publish_presence(_session: AsyncSession, job: JobInfo) -> None:
    """Wake up the chat channel after an ephemeral heartbeat.

    The payload carries identifiers and the two flags only; the truth is the
    ephemeral REST state, which the chat members read after the wakeup. The
    channel is granted to members only, so an outsider cannot observe the
    activity.
    """
    chat_id = UUID(str(job.payload["chat_id"]))
    await publish_channel(chat_channel(chat_id).name, dict(job.payload), job.id)
