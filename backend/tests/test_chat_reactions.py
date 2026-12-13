"""Real ordinary-chat reaction routes on synthetic PostgreSQL/Redis."""

import asyncio
from datetime import timedelta
from uuid import UUID, uuid4

import httpx2
import pytest
from pydantic import SecretStr
from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncEngine

from campus.core import clock
from campus.core.db import create_session_factory
from campus.core.outbox import OutboxMessage
from campus.modules.account_deletion import anonymize_due_accounts
from campus.modules.chat.models import ChatMessageReaction
from campus.modules.chat.retention import archive_messages, purge_empty_chats
from campus.modules.identity import User
from tests.test_chat import ROOT, account, chat_auth, create_chat, history, send_message
from tests.test_chat_blocklist import block
from tests.test_chat_groups import (
    Reference,
    cancel_interaction,
    group_of,
    publish_event,
    reference,
    signup,
)
from tests.test_chat_groups import (
    account as group_account,
)
from tests.test_identity import Auth
from tests.test_profile import Account

__all__ = ["chat_auth", "reference"]


def keyed(account_: Account, key: str | None = None) -> dict[str, str]:
    return {**account_.headers, "Idempotency-Key": key or str(uuid4())}


async def react(
    account_: Account,
    room: str,
    message: str,
    kind: str | None,
    *,
    key: str | None = None,
) -> httpx2.Response:
    return await account_.auth.client.request(
        "PUT" if kind is not None else "DELETE",
        f"{ROOT}/{room}/messages/{message}/reaction",
        json={"kind": kind} if kind is not None else None,
        headers=keyed(account_, key),
    )


async def counts(account_: Account, room: str, *ids: str) -> httpx2.Response:
    return await account_.auth.client.get(
        f"{ROOT}/{room}/message-reactions",
        params=[("message_id", message_id) for message_id in ids],
        headers=account_.headers,
    )


async def message(sender: Account, room: str) -> str:
    sent = await send_message(sender, room, "Synthetic campus message")
    assert sent.status_code == 201, sent.text
    message_id: str = sent.json()["id"]
    return message_id


async def test_reaction_batch_and_atomic_idempotent_changes(
    chat_auth: Auth,
) -> None:
    alice = await account(chat_auth, "alice@university.example")
    bob = await account(chat_auth, "bob@university.example")
    outsider = await account(chat_auth, "outsider@university.example")
    room = (await create_chat(alice, bob)).json()["id"]
    foreign = (await create_chat(alice, outsider)).json()["id"]
    target = await message(alice, room)
    empty = await message(alice, room)
    other = await message(alice, foreign)
    before = set(await chat_auth.db.scalars(select(OutboxMessage.id)))
    key = str(uuid4())
    for reply in await asyncio.gather(
        react(alice, room, target, "like", key=key),
        react(alice, room, target, "like", key=key),
        react(alice, room, target, "like"),
    ):
        assert reply.status_code == 204, reply.text
    conflict = await react(alice, room, target, "love", key=key)
    assert conflict.status_code == 422
    assert conflict.json()["code"] == "idempotency_key_reused"
    assert (await react(alice, room, target, "wow")).status_code == 204
    assert (await react(alice, room, target, "like", key=key)).status_code == 204
    assert (await react(bob, room, target, "like")).status_code == 204
    assert (await react(bob, room, target, "unsupported")).status_code == 422
    view = await counts(bob, room, empty, target, other, str(uuid4()))
    assert view.status_code == 200, view.text
    assert view.headers["cache-control"] == "private, no-store"
    assert view.json() == {
        "items": [
            {"message_id": empty, "counts": [], "own_kind": None},
            {
                "message_id": target,
                "counts": [{"kind": "like", "count": 1}, {"kind": "wow", "count": 1}],
                "own_kind": "like",
            },
        ]
    }
    assert (await counts(alice, room, target)).json()["items"][0]["own_kind"] == "wow"
    assert (await counts(outsider, room, target)).status_code == 404
    assert (await react(outsider, room, target, "wow")).status_code == 404
    assert (await react(alice, room, other, "wow")).status_code == 404
    assert (await counts(bob, room, target, target)).status_code == 422
    assert (
        await counts(bob, room, *(str(uuid4()) for _ in range(41)))
    ).status_code == 422
    assert (await react(bob, room, target, None)).status_code == 204
    assert (await react(bob, room, target, None)).status_code == 204
    messages = (await history(alice, room)).json()["items"]
    target_row = next(row for row in messages if row["id"] == target)
    assert target_row["version"] == 1
    assert "counts" not in target_row
    assert set(await chat_auth.db.scalars(select(OutboxMessage.id))) == before


async def test_reaction_archive_block_delete_and_cached_leave(chat_auth: Auth) -> None:
    alice = await account(chat_auth, "alice@university.example")
    bob = await account(chat_auth, "bob@university.example")
    room = (await create_chat(alice, bob)).json()["id"]
    first = await message(alice, room)
    second = await message(alice, room)
    original = str(uuid4())
    assert (await react(bob, room, first, "love", key=original)).status_code == 204
    assert (await react(bob, room, second, "sad")).status_code == 204
    assert isinstance(chat_auth.db.bind, AsyncEngine)
    report = await archive_messages(
        create_session_factory(chat_auth.db.bind),
        chat_auth.settings.model_copy(
            update={"chat_message_archive_after": timedelta(0)}
        ),
    )
    assert report["archived"] == 2
    assert (await counts(bob, room, first)).json()["items"][0]["own_kind"] == "love"
    assert (await block(alice, bob)).status_code == 201
    assert (await react(bob, room, first, "love", key=original)).status_code == 403
    assert (await react(bob, room, first, "wow")).status_code == 403
    remove_key = str(uuid4())
    assert (await react(bob, room, first, None, key=remove_key)).status_code == 204
    assert (await counts(alice, room, first)).json()["items"][0]["counts"] == []
    api = chat_auth.client
    assert (
        await api.delete(f"{ROOT}/{room}/messages/{second}", headers=keyed(alice))
    ).status_code == 204
    assert (await counts(alice, room, second)).json()["items"] == []
    assert (await react(alice, room, second, None)).status_code == 404
    assert (
        await chat_auth.db.scalar(
            select(ChatMessageReaction).where(
                ChatMessageReaction.message_id == UUID(second)
            )
        )
        is None
    )
    assert (
        await api.delete(f"{ROOT}/{room}/membership", headers=keyed(bob))
    ).status_code == 204
    assert (await react(bob, room, first, None, key=remove_key)).status_code == 404
    assert (await counts(bob, room, first)).status_code == 404


async def test_reactions_follow_group_membership_not_personal_block(
    chat_auth: Auth, reference: Reference
) -> None:
    organizer = await group_account(
        chat_auth, reference.places, "organizer@university.example"
    )
    member = await group_account(
        chat_auth, reference.places, "member@university.example"
    )
    listing = await publish_event(organizer, reference)
    participation = (await signup(member, listing)).json()["interaction"]
    room = (await group_of(organizer, listing))["id"]
    target = await message(organizer, room)
    assert (await block(organizer, member)).status_code == 201
    key = str(uuid4())
    assert (await react(member, room, target, "laugh", key=key)).status_code == 204
    assert (await counts(organizer, room, target)).json()["items"][0]["counts"] == [
        {"kind": "laugh", "count": 1}
    ]
    assert (await cancel_interaction(member, listing, participation)).status_code == 200
    assert (await react(member, room, target, "laugh", key=key)).status_code == 404
    assert (await counts(member, room, target)).status_code == 404


async def test_reactions_removed_on_real_anonymization_and_whole_chat_purge(
    chat_auth: Auth,
) -> None:
    alice = await account(chat_auth, "alice@university.example")
    bob = await account(chat_auth, "bob@university.example")
    room = (await create_chat(alice, bob)).json()["id"]
    target = await message(alice, room)
    assert (await react(alice, room, target, "like")).status_code == 204
    assert (await react(bob, room, target, "wow")).status_code == 204

    gone = UUID(bob.tokens["user"]["id"])
    await chat_auth.db.execute(
        update(User)
        .where(User.id == gone)
        .values(deletion_due_at=clock.now() - timedelta(seconds=1))
    )
    await chat_auth.db.commit()
    settings = chat_auth.settings.model_copy(
        update={"registration_guard_secret": SecretStr("synthetic-local-guard")}
    )
    assert (
        await anonymize_due_accounts(chat_auth.app.state.session_factory, settings) == 1
    )
    assert (await counts(alice, room, target)).json()["items"][0] == {
        "message_id": target,
        "counts": [{"kind": "like", "count": 1}],
        "own_kind": "like",
    }
    assert (
        await chat_auth.db.scalar(
            select(ChatMessageReaction).where(ChatMessageReaction.user_id == gone)
        )
        is None
    )

    # Separate ordinary chat proves whole-chat FK cascade on real retention.
    charlie = await account(chat_auth, "charlie@university.example")
    other = (await create_chat(alice, charlie)).json()["id"]
    other_message = await message(alice, other)
    assert (await react(alice, other, other_message, "wow")).status_code == 204
    for member in (alice, charlie):
        assert (
            await chat_auth.client.delete(
                f"{ROOT}/{other}/membership", headers=keyed(member)
            )
        ).status_code == 204
    assert isinstance(chat_auth.db.bind, AsyncEngine)
    report = await purge_empty_chats(
        create_session_factory(chat_auth.db.bind),
        settings.model_copy(update={"chat_retention": timedelta(0)}),
    )
    assert report["chats"] >= 1
    assert (
        await chat_auth.db.scalar(
            select(ChatMessageReaction).where(
                ChatMessageReaction.chat_id == UUID(other)
            )
        )
        is None
    )


@pytest.mark.parametrize("remove", [False, True])
async def test_concurrent_reaction_and_message_change(
    chat_auth: Auth, remove: bool
) -> None:
    alice = await account(chat_auth, "edit-author@university.example")
    bob = await account(chat_auth, "edit-reader@university.example")
    room = (await create_chat(alice, bob)).json()["id"]
    target = await message(alice, room)
    api = chat_auth.client
    path = f"{ROOT}/{room}/messages/{target}"
    change = (
        api.delete(path, headers=keyed(alice))
        if remove
        else api.patch(
            path, json={"text": "Edited synthetic text"}, headers=keyed(alice)
        )
    )
    reaction, result = await asyncio.gather(react(bob, room, target, "like"), change)
    assert result.status_code == (204 if remove else 200), result.text
    assert reaction.status_code in ({204, 404} if remove else {204}), reaction.text

    view = await counts(bob, room, target)
    assert view.status_code == 200, view.text
    items = view.json()["items"]
    if remove:
        assert items == []
    else:
        assert items == [
            {
                "message_id": target,
                "counts": [{"kind": "like", "count": 1}],
                "own_kind": "like",
            }
        ]
