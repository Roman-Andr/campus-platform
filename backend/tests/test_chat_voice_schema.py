"""Voice metadata on synthetic PostgreSQL, without audio bytes or runtime routes."""

from datetime import timedelta
from uuid import UUID, uuid4

import pytest
import time_machine
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncEngine, AsyncSession

from campus.core import clock
from campus.core.db import create_session_factory
from campus.modules.chat.models import (
    ChatMessage,
    ChatMessageArchive,
    ChatMessageHistory,
)
from campus.modules.chat.retention import archive_messages
from campus.modules.chat.service import post_message
from campus.modules.files.models import CHAT_VOICE, File
from tests.test_chat import account, chat_auth, create_chat
from tests.test_chat_groups import Reference, reference
from tests.test_chat_groups import account as profiled_account
from tests.test_identity import Auth

__all__ = ["chat_auth", "reference"]


def _voice_file(owner_id: UUID, chat_id: UUID, **overrides: object) -> File:
    file_id = uuid4()
    now = clock.now()
    values: dict[str, object] = {
        "id": file_id,
        "owner_id": owner_id,
        "chat_id": chat_id,
        "purpose": CHAT_VOICE,
        "key": f"chat-voice/{file_id}/raw.pcm",
        "status": "pending",
        "size": 2,
        "upload_expires_at": now + timedelta(minutes=5),
        "expires_at": now + timedelta(hours=1),
        "voice_request_key": uuid4(),
    }
    return File(**(values | overrides))


async def _reject(db: AsyncSession, file: File) -> None:
    async def write() -> None:
        async with db.begin_nested():
            db.add(file)
            await db.flush()

    with pytest.raises(IntegrityError):
        await write()


async def test_voice_file_constraints_enforce_exact_metadata(chat_auth: Auth) -> None:
    alice = await account(chat_auth, "alice@university.example")
    bob = await account(chat_auth, "bob@university.example")
    chat_id = UUID((await create_chat(alice, bob)).json()["id"])
    owner_id = UUID(alice.tokens["user"]["id"])
    request_key = uuid4()
    chat_auth.db.add(_voice_file(owner_id, chat_id, voice_request_key=request_key))
    await chat_auth.db.flush()
    invalid_cases: list[dict[str, object]] = [
        {"size": 3},
        {"size": 1_920_002},
        {"status": "ready", "voice_digest": None},
        {"status": "ready", "voice_digest": "Z" * 64},
        {"key": "not-a-voice-key"},
        {"voice_request_key": request_key},
    ]
    for invalid in invalid_cases:
        await _reject(chat_auth.db, _voice_file(owner_id, chat_id, **invalid))
    await chat_auth.db.rollback()


async def test_voice_draft_is_unavailable_to_generic_photo_routes(
    chat_auth: Auth, reference: Reference
) -> None:
    alice = await profiled_account(
        chat_auth, reference.places, "alice@university.example"
    )
    bob = await account(chat_auth, "bob@university.example")
    chat_id = UUID((await create_chat(alice, bob)).json()["id"])
    owner_id = UUID(alice.tokens["user"]["id"])
    file = _voice_file(owner_id, chat_id)
    chat_auth.db.add(file)
    await chat_auth.db.commit()
    file_id = file.id
    api = chat_auth.client
    generic = f"/api/v1/files/{file_id}"
    read = await api.get(generic, headers=alice.headers)
    complete = await api.post(
        f"{generic}/complete",
        headers={**alice.headers, "Idempotency-Key": str(uuid4())},
    )
    assert read.status_code == 404, read.text
    assert complete.status_code == 404, complete.text
    await chat_auth.db.refresh(file)
    assert file.status == "pending"


async def test_archiving_preserves_canonical_voice_only_marker(chat_auth: Auth) -> None:
    alice = await account(chat_auth, "alice@university.example")
    bob = await account(chat_auth, "bob@university.example")
    chat_id = UUID((await create_chat(alice, bob)).json()["id"])
    owner_id = UUID(alice.tokens["user"]["id"])
    now = clock.now()

    # Reserve a synthetic legacy row with the real partition/dedup metadata,
    # then exercise storage and archives with a voice-only DB row. Not send API.
    with time_machine.travel(now - timedelta(days=400), tick=False):
        old, created = await post_message(
            chat_auth.db,
            chat_id=chat_id,
            sender_id=owner_id,
            client_id=uuid4(),
            text="synthetic partition fixture",
            settings=chat_auth.settings,
        )
        assert created
        old_id = old.id
        old.text = ""
        old.has_voice = True
        chat_auth.db.add(
            _voice_file(
                owner_id,
                chat_id,
                message_id=old_id,
                message_position=0,
                status="ready",
                voice_digest="a" * 64,
            )
        )
        await chat_auth.db.commit()

    assert isinstance(chat_auth.db.bind, AsyncEngine)
    sessions = create_session_factory(chat_auth.db.bind)
    report = await archive_messages(sessions, chat_auth.settings)
    assert report["archived"] == 1
    assert report["failed"] == 0
    chat_auth.db.expire_all()
    assert (
        await chat_auth.db.scalar(select(ChatMessage).where(ChatMessage.id == old_id))
        is None
    )
    archived = await chat_auth.db.scalar(
        select(ChatMessageArchive).where(ChatMessageArchive.id == old_id)
    )
    history_row = await chat_auth.db.scalar(
        select(ChatMessageHistory).where(ChatMessageHistory.id == old_id)
    )
    assert archived is not None
    assert history_row is not None
    assert archived.has_voice
    assert history_row.has_voice
    assert not archived.forwarded
    assert not history_row.forwarded
    assert archived.text == ""
    assert history_row.text == ""
    await chat_auth.db.rollback()
