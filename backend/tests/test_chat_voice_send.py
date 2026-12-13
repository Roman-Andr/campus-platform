"""Voice-only ordinary send domain, using synthetic metadata with no objects."""

from datetime import timedelta
from typing import Any
from uuid import UUID, uuid4

import pytest
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.outbox import OutboxMessage
from campus.core.web import ProblemError
from campus.core.web.routing import member_action_actor
from campus.modules.chat.models import ChatMessage, ChatMessageDedup
from campus.modules.chat.service import (
    CHAT_MESSAGE_CONFLICT,
    CHAT_MESSAGE_INVALID,
    MESSAGE_TOPIC,
    body_fingerprint,
    content_hash,
    post_message,
    require_current_voice_send_replay,
    voice_fingerprint,
)
from campus.modules.chat.voice_reservations import reserve_chat_voice
from campus.modules.files import File
from tests.test_chat import ROOT, account, chat_auth, create_chat
from tests.test_identity import Auth
from tests.test_profile import Account

__all__ = ["chat_auth"]


async def _chat(a: Account, b: Account) -> UUID:
    response = await create_chat(a, b)
    assert response.status_code == 201, response.text
    return UUID(response.json()["id"])


def _actor(account_: Account) -> UUID:
    return UUID(account_.tokens["user"]["id"])


async def _ready(db: AsyncSession, chat_id: UUID, sender_id: UUID) -> File:
    lease = await reserve_chat_voice(
        db, chat_id=chat_id, owner_id=sender_id, request_key=uuid4(), size=32_000
    )
    row = await db.get_one(File, lease.id)
    row.status = "ready"
    row.voice_digest = "7" * 64
    await db.flush()
    return row


async def test_voice_once_and_fresh_live_replay(chat_auth: Auth) -> None:
    alice = await account(chat_auth, "voice-send-a@university.example")
    bob = await account(chat_auth, "voice-send-b@university.example")
    chat = await _chat(alice, bob)
    user = _actor(alice)
    db = chat_auth.db
    first = await _ready(db, chat, user)
    second = await _ready(db, chat, user)
    client = uuid4()

    options: dict[str, Any] = {
        "chat_id": chat,
        "sender_id": user,
        "client_id": client,
        "text": "",
        "settings": chat_auth.settings,
        "voice_id": first.id,
    }
    message, made = await post_message(db, **options)
    assert made
    assert message.has_voice
    assert message.text == ""
    assert not message.has_documents
    assert not message.forwarded
    assert not message.via_assistant
    assert first.message_id == message.id
    assert first.message_position == 0
    await db.flush()
    row = await db.get_one(ChatMessageDedup, (chat, client))
    assert row.content_hash == content_hash("")
    assert row.content_fingerprint == voice_fingerprint(first.id)
    assert voice_fingerprint(first.id) != body_fingerprint(content_hash(""), None, ())
    with pytest.raises(ProblemError) as changed:
        await post_message(db, **{**options, "voice_id": second.id})
    assert changed.value.problem_type == CHAT_MESSAGE_CONFLICT
    with pytest.raises(ProblemError) as different_client:
        await post_message(db, **{**options, "client_id": uuid4()})
    assert different_client.value.problem_type.code == "not_found"

    replay, made = await post_message(db, **options)
    assert not made
    assert replay.id == message.id
    cached = await require_current_voice_send_replay(
        db, chat_id=chat, sender_id=user, client_id=client, voice_id=first.id
    )
    assert cached.id == message.id
    events = (
        await db.scalars(
            select(OutboxMessage).where(OutboxMessage.topic == MESSAGE_TOPIC)
        )
    ).all()
    [event] = [
        item for item in events if item.payload.get("message_id") == str(message.id)
    ]
    assert "voice_id" not in event.payload
    assert "text" not in event.payload
    assert "key" not in event.payload

    live = await db.get_one(ChatMessage, (message.id, message.created_at))
    live.deleted_at = clock.now()
    live.text = " "
    await db.flush()
    with pytest.raises(ProblemError) as deleted:
        await post_message(db, **options)
    assert deleted.value.problem_type.code == "not_found"
    with pytest.raises(ProblemError) as stale_key:
        await require_current_voice_send_replay(
            db, chat_id=chat, sender_id=user, client_id=client, voice_id=first.id
        )
    assert stale_key.value.problem_type.code == "not_found"


async def test_voice_excludes_text_reply_photos_docs_and_assistant(
    chat_auth: Auth,
) -> None:
    alice = await account(chat_auth, "voice-mix-a@university.example")
    bob = await account(chat_auth, "voice-mix-b@university.example")
    chat = await _chat(alice, bob)
    user = _actor(alice)
    db = chat_auth.db
    media = await _ready(db, chat, user)
    options: dict[str, Any] = {
        "chat_id": chat,
        "sender_id": user,
        "client_id": uuid4(),
        "text": "",
        "settings": chat_auth.settings,
        "voice_id": media.id,
    }
    for incompatible in (
        {"text": "mixed"},
        {"text": " "},
        {"reply_to_id": uuid4()},
        {"photo_ids": [uuid4()]},
        {"document_ids": [uuid4()]},
    ):
        with pytest.raises(ProblemError) as refused:
            await post_message(db, **{**options, **incompatible})
        assert refused.value.problem_type == CHAT_MESSAGE_INVALID
    token = member_action_actor.set(user)
    try:
        with pytest.raises(ProblemError) as assistant:
            await post_message(db, **options)
        assert assistant.value.problem_type == CHAT_MESSAGE_INVALID
    finally:
        member_action_actor.reset(token)
    assert media.message_id is None


async def test_voice_checks_exact_scope_expiry_and_active_membership(
    chat_auth: Auth,
) -> None:
    alice = await account(chat_auth, "voice-scope-a@university.example")
    bob = await account(chat_auth, "voice-scope-b@university.example")
    carol = await account(chat_auth, "voice-scope-c@university.example")
    chat = await _chat(alice, bob)
    elsewhere = await _chat(alice, carol)
    user = _actor(alice)
    db = chat_auth.db
    media = await _ready(db, chat, user)
    options: dict[str, Any] = {
        "chat_id": chat,
        "sender_id": user,
        "client_id": uuid4(),
        "text": "",
        "settings": chat_auth.settings,
        "voice_id": media.id,
    }
    for mismatch in ({"sender_id": _actor(bob)}, {"chat_id": elsewhere}):
        with pytest.raises(ProblemError) as hidden:
            await post_message(db, **{**options, **mismatch})
        assert hidden.value.problem_type.code == "not_found"
    media.upload_expires_at = clock.now() - timedelta(seconds=1)
    await db.flush()
    with pytest.raises(ProblemError) as expired:
        await post_message(db, **options)
    assert expired.value.problem_type.code == "not_found"
    assert media.message_id is None
    await db.commit()

    left = await chat_auth.client.delete(
        f"{ROOT}/{chat}/membership",
        headers={**alice.headers, "Idempotency-Key": str(uuid4())},
    )
    assert left.status_code == 204, left.text
    with pytest.raises(ProblemError) as not_member:
        await post_message(db, **options)
    assert not_member.value.problem_type.code == "chat_not_found"
