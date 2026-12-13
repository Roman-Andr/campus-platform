"""Repository-level voice lease cases on the synthetic chat database."""

import asyncio
from uuid import UUID, uuid4

import pytest
import time_machine
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from campus.core import clock
from campus.core.web import ProblemError
from campus.modules.chat.voice_reservations import (
    VOICE_LEASE_RECORD_LIMIT,
    VOICE_OWNER_PENDING_LIMIT,
    VOICE_PENDING_LIMIT,
    VOICE_RESERVATION_CONFLICT,
    VOICE_RESERVATION_INVALID,
    VOICE_RESERVATION_LIMIT,
    VOICE_RESERVATION_TTL,
    VoiceReservation,
    cancel_chat_voice,
    reserve_chat_voice,
)
from campus.modules.files import File
from tests.test_chat import ROOT, account, chat_auth, create_chat, sessions
from tests.test_identity import Auth
from tests.test_profile import Account

__all__ = ["chat_auth", "sessions"]


def _id(actor: Account) -> UUID:
    return UUID(actor.tokens["user"]["id"])


async def _chat(a: Account, b: Account) -> UUID:
    response = await create_chat(a, b)
    assert response.status_code == 201, response.text
    return UUID(response.json()["id"])


async def _reserve(
    db: AsyncSession, chat: UUID, actor: Account, key: UUID, *, size: int = 32_000
) -> VoiceReservation:
    return await reserve_chat_voice(
        db, chat_id=chat, owner_id=_id(actor), request_key=key, size=size
    )


async def _cancel(
    db: AsyncSession, chat: UUID, actor: Account, lease: VoiceReservation
) -> None:
    await cancel_chat_voice(db, chat_id=chat, owner_id=_id(actor), voice_id=lease.id)


async def test_exact_retry_and_cancel_are_chat_and_owner_scoped(
    chat_auth: Auth,
) -> None:
    alice = await account(chat_auth, "voice-alice@university.example")
    bob = await account(chat_auth, "voice-bob@university.example")
    other = await account(chat_auth, "voice-other@university.example")
    room = await _chat(alice, bob)
    elsewhere = await _chat(alice, other)
    db = chat_auth.db
    key = uuid4()
    with pytest.raises(ProblemError) as invalid:
        await _reserve(db, room, alice, key, size=3)
    assert invalid.value.problem_type == VOICE_RESERVATION_INVALID

    lease = await _reserve(db, room, alice, key)
    assert lease.state == "pending"
    assert await _reserve(db, room, alice, key) == lease
    with pytest.raises(ProblemError) as changed:
        await _reserve(db, room, alice, key, size=64_000)
    assert changed.value.problem_type == VOICE_RESERVATION_CONFLICT
    for wrong_room, wrong_actor in ((room, bob), (elsewhere, alice)):
        with pytest.raises(ProblemError) as hidden:
            await _cancel(db, wrong_room, wrong_actor, lease)
        assert hidden.value.problem_type.code == "not_found"
    with pytest.raises(ProblemError) as outsider:
        await _reserve(db, room, other, uuid4())
    assert outsider.value.problem_type.code == "chat_not_found"

    await _cancel(db, room, alice, lease)
    await _cancel(db, room, alice, lease)
    with pytest.raises(ProblemError) as cancelled:
        await _reserve(db, room, alice, key)
    assert cancelled.value.problem_type == VOICE_RESERVATION_CONFLICT
    other_key = await _reserve(db, room, alice, uuid4())
    assert other_key.id != lease.id
    await db.commit()


async def test_expiry_does_not_renew_same_key_and_leave_hides_lease(
    chat_auth: Auth,
) -> None:
    alice = await account(chat_auth, "voice-expiry@university.example")
    bob = await account(chat_auth, "voice-leave@university.example")
    room = await _chat(alice, bob)
    key = uuid4()
    db = chat_auth.db
    with time_machine.travel(clock.now(), tick=False):
        lease = await _reserve(db, room, alice, key)
        assert lease.expires_at == clock.now() + VOICE_RESERVATION_TTL
        await db.commit()
    with time_machine.travel(lease.expires_at, tick=False):
        with pytest.raises(ProblemError) as expired:
            await _reserve(db, room, alice, key)
        assert expired.value.problem_type == VOICE_RESERVATION_CONFLICT
        await db.rollback()

    left = await chat_auth.client.delete(
        f"{ROOT}/{room}/membership",
        headers={**alice.headers, "Idempotency-Key": str(uuid4())},
    )
    assert left.status_code == 204, left.text
    with pytest.raises(ProblemError) as no_access:
        await _cancel(db, room, alice, lease)
    assert no_access.value.problem_type.code == "chat_not_found"


async def test_cancel_rejects_linked_but_allows_unlinked_ready(chat_auth: Auth) -> None:
    alice = await account(chat_auth, "voice-ready@university.example")
    bob = await account(chat_auth, "voice-receiver@university.example")
    room = await _chat(alice, bob)
    db = chat_auth.db
    key = uuid4()
    draft = await _reserve(db, room, alice, key)
    row = await db.get_one(File, draft.id)
    row.status = "ready"
    row.voice_digest = "a" * 64
    await db.flush()
    assert (await _reserve(db, room, alice, key)).state == "ready"
    await _cancel(db, room, alice, draft)
    assert row.status == "rejected"
    assert row.voice_digest == "a" * 64

    draft = await _reserve(db, room, alice, uuid4())
    row = await db.get_one(File, draft.id)
    row.status = "ready"
    row.voice_digest = "a" * 64
    row.message_id = uuid4()  # Synthetic exact back-reference, not a send.
    row.message_position = 0
    await db.flush()
    with pytest.raises(ProblemError) as visible:
        await _cancel(db, room, alice, draft)
    assert visible.value.problem_type == VOICE_RESERVATION_CONFLICT
    assert row.status == "ready"
    assert row.voice_digest == "a" * 64


async def test_pending_admission_serializes_across_members(
    chat_auth: Auth, sessions: async_sessionmaker[AsyncSession]
) -> None:
    alice = await account(chat_auth, "voice-parallel-a@university.example")
    bob = await account(chat_auth, "voice-parallel-b@university.example")
    room = await _chat(alice, bob)

    async def reserve(index: int) -> VoiceReservation:
        actor = alice if index % 2 else bob
        async with sessions() as db, db.begin():
            return await _reserve(db, room, actor, uuid4())

    attempts = await asyncio.gather(
        *(reserve(n) for n in range(VOICE_PENDING_LIMIT + 1)), return_exceptions=True
    )
    assert (
        sum(isinstance(value, VoiceReservation) for value in attempts)
        == VOICE_PENDING_LIMIT
    )
    [denied] = [value for value in attempts if not isinstance(value, VoiceReservation)]
    assert isinstance(denied, ProblemError)
    assert denied.problem_type == VOICE_RESERVATION_LIMIT


async def test_cancellations_do_not_bypass_chat_admission_budget(
    chat_auth: Auth,
) -> None:
    alice = await account(chat_auth, "voice-budget-a@university.example")
    bob = await account(chat_auth, "voice-budget-b@university.example")
    room = await _chat(alice, bob)
    db = chat_auth.db
    now = clock.now()
    with time_machine.travel(now, tick=False):
        for _ in range(VOICE_LEASE_RECORD_LIMIT):
            lease = await _reserve(db, room, alice, uuid4())
            await _cancel(db, room, alice, lease)
        with pytest.raises(ProblemError) as cap:
            await _reserve(db, room, bob, uuid4())
        assert cap.value.problem_type == VOICE_RESERVATION_LIMIT
        await db.commit()
    with time_machine.travel(now + VOICE_RESERVATION_TTL, tick=False):
        assert (await _reserve(db, room, bob, uuid4())).state == "pending"


async def test_owner_cap_serializes_allocations_across_different_chats(
    chat_auth: Auth, sessions: async_sessionmaker[AsyncSession]
) -> None:
    owner = await account(chat_auth, "voice-owner-budget@university.example")
    peers = [
        await account(chat_auth, f"voice-owner-peer-{number}@university.example")
        for number in range(3)
    ]
    rooms = [await _chat(owner, peer) for peer in peers]

    async def reserve(index: int) -> VoiceReservation:
        async with sessions() as db, db.begin():
            return await _reserve(db, rooms[index % len(rooms)], owner, uuid4())

    attempts = await asyncio.gather(
        *(reserve(n) for n in range(VOICE_OWNER_PENDING_LIMIT + 1)),
        return_exceptions=True,
    )
    assert (
        sum(isinstance(value, VoiceReservation) for value in attempts)
        == VOICE_OWNER_PENDING_LIMIT
    )
    [denied] = [value for value in attempts if not isinstance(value, VoiceReservation)]
    assert isinstance(denied, ProblemError)
    assert denied.problem_type == VOICE_RESERVATION_LIMIT
    async with sessions() as db, db.begin():
        assert (await _reserve(db, rooms[0], peers[0], uuid4())).state == "pending"
