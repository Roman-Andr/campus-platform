"""Shared ordinary-chat pins on the isolated PostgreSQL/Redis test app."""

import asyncio
from datetime import timedelta
from typing import Any
from uuid import UUID, uuid4

import time_machine
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from campus.core import clock
from campus.modules.chat.retention import archive_messages
from campus.modules.chat.service import post_message
from tests.test_chat import (
    ROOT,
    account,
    chat_auth,
    create_chat,
    send_message,
    sessions,
)
from tests.test_chat_groups import (
    Reference,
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

__all__ = ["chat_auth", "reference", "sessions"]


def keyed(user: Account) -> dict[str, str]:
    return {**user.headers, "Idempotency-Key": str(uuid4())}


async def _message(user: Account, chat: str, text: str) -> dict[str, Any]:
    response = await send_message(user, chat, text)
    assert response.status_code == 201, response.text
    return dict(response.json())


async def test_personal_shared_scope_and_replay(chat_auth: Auth) -> None:
    alice = await account(chat_auth, "pin-alice@university.example")
    bob = await account(chat_auth, "pin-bob@university.example")
    other = await account(chat_auth, "pin-other@university.example")
    chat = (await create_chat(alice, bob)).json()["id"]
    elsewhere = (await create_chat(alice, other)).json()["id"]
    original = await _message(alice, chat, "not copied as a preview")
    unrelated = await _message(alice, elsewhere, "another conversation")
    client = chat_auth.client
    root = f"{ROOT}/{chat}/pins"
    path = f"{root}/{original['id']}"
    key = keyed(bob)
    assert (await client.get(root, headers=other.headers)).status_code == 404
    assert (await client.put(path, headers=keyed(other))).status_code == 404
    assert (
        await client.put(f"{root}/{unrelated['id']}", headers=keyed(alice))
    ).status_code == 404
    assert (await client.put(path, headers=key)).status_code == 204
    shown = await client.get(root, headers=alice.headers)
    assert shown.status_code == 200, shown.text
    assert shown.headers["Cache-Control"] == "private, no-store"
    item = shown.json()["items"][0]
    assert set(item) == {"message_id", "sequence", "pinned_at"}
    assert item["message_id"] == original["id"]
    assert item["sequence"] == original["sequence"]
    assert shown.json()["can_manage"] is True
    assert (await client.put(path, headers=keyed(alice))).status_code == 204
    assert (await client.get(root, headers=bob.headers)).json() == shown.json()
    assert (await client.delete(path, headers=keyed(alice))).status_code == 204
    assert (await client.delete(path, headers=keyed(alice))).status_code == 204
    # A transport repeat after the later unpin cannot silently re-add it.
    assert (await client.put(path, headers=key)).status_code == 204
    empty = await client.get(root, headers=alice.headers)
    assert empty.json() == {"can_manage": True, "items": []}
    left = await client.delete(f"{ROOT}/{chat}/membership", headers=keyed(bob))
    assert left.status_code == 204, left.text
    assert (await client.put(path, headers=key)).status_code == 404
    assert (await client.get(root, headers=bob.headers)).status_code == 404


async def test_group_only_organizer_manages(
    chat_auth: Auth, reference: Reference
) -> None:
    owner = await group_account(
        chat_auth, reference.places, "pin-owner@university.example"
    )
    viewer = await group_account(
        chat_auth, reference.places, "pin-viewer@university.example"
    )
    event = await publish_event(owner, reference)
    registered = await signup(viewer, event)
    assert registered.status_code == 200, registered.text
    chat = (await group_of(viewer, event))["id"]
    source = await _message(viewer, chat, "ordinary participant source")
    client = chat_auth.client
    root = f"{ROOT}/{chat}/pins"
    path = f"{root}/{source['id']}"
    assert (await client.put(path, headers=keyed(viewer))).status_code == 403
    assert (await client.put(path, headers=keyed(owner))).status_code == 204
    viewed = await client.get(root, headers=viewer.headers)
    assert viewed.status_code == 200, viewed.text
    assert viewed.json()["can_manage"] is False
    assert viewed.json()["items"][0]["message_id"] == source["id"]
    assert (await client.delete(path, headers=keyed(viewer))).status_code == 403
    assert (await client.delete(path, headers=keyed(owner))).status_code == 204


async def test_parallel_capacity_and_deleted_pin_pruning(chat_auth: Auth) -> None:
    alice = await account(chat_auth, "cap-alice@university.example")
    bob = await account(chat_auth, "cap-bob@university.example")
    chat = (await create_chat(alice, bob)).json()["id"]
    ids = [(await _message(alice, chat, f"sample {i}"))["id"] for i in range(6)]
    client = chat_auth.client
    root = f"{ROOT}/{chat}/pins"
    first_key = keyed(alice)
    for item in ids[:4]:
        headers = first_key if item == ids[0] else keyed(alice)
        assert (await client.put(f"{root}/{item}", headers=headers)).status_code == 204
    outcomes = await asyncio.gather(
        client.put(f"{root}/{ids[4]}", headers=keyed(alice)),
        client.put(f"{root}/{ids[5]}", headers=keyed(bob)),
    )
    assert sorted(response.status_code for response in outcomes) == [204, 409]
    assert (
        next(response for response in outcomes if response.status_code == 409).json()[
            "code"
        ]
        == "chat_pin_limit"
    )
    deleted = await client.delete(
        f"{ROOT}/{chat}/messages/{ids[0]}", headers=keyed(alice)
    )
    assert deleted.status_code == 204, deleted.text
    current = await client.get(root, headers=bob.headers)
    assert len(current.json()["items"]) == 4
    assert ids[0] not in {item["message_id"] for item in current.json()["items"]}
    # A cached successful action does not bypass current source visibility.
    assert (await client.put(f"{root}/{ids[0]}", headers=first_key)).status_code == 404
    assert (
        await client.delete(f"{root}/{ids[0]}", headers=keyed(alice))
    ).status_code == 404
    retry = ids[4] if outcomes[0].status_code == 409 else ids[5]
    assert (
        await client.put(f"{root}/{retry}", headers=keyed(alice))
    ).status_code == 204
    assert len((await client.get(root, headers=bob.headers)).json()["items"]) == 5


async def test_a_pin_survives_movement_to_archive(
    chat_auth: Auth, sessions: async_sessionmaker[AsyncSession]
) -> None:
    alice = await account(chat_auth, "archive-alice@university.example")
    bob = await account(chat_auth, "archive-bob@university.example")
    chat = (await create_chat(alice, bob)).json()["id"]
    with time_machine.travel(clock.now() - timedelta(days=400), tick=False):
        message, created = await post_message(
            chat_auth.db,
            chat_id=UUID(chat),
            sender_id=UUID(alice.tokens["user"]["id"]),
            client_id=uuid4(),
            text="retained archive source",
            settings=chat_auth.settings,
        )
        assert created
        await chat_auth.db.commit()
        message_id = message.id
    client = chat_auth.client
    root = f"{ROOT}/{chat}/pins"
    assert (
        await client.put(f"{root}/{message_id}", headers=keyed(alice))
    ).status_code == 204
    previous = (await client.get(root, headers=bob.headers)).json()
    assert (await archive_messages(sessions, chat_auth.settings))["archived"] == 1
    assert (await client.get(root, headers=bob.headers)).json() == previous
    assert (
        await client.delete(f"{root}/{message_id}", headers=keyed(alice))
    ).status_code == 204


async def test_concurrent_pin_and_message_delete_never_lists_source(
    chat_auth: Auth,
) -> None:
    alice = await account(chat_auth, "race-alice@university.example")
    bob = await account(chat_auth, "race-bob@university.example")
    chat = (await create_chat(alice, bob)).json()["id"]
    message_id = (await _message(alice, chat, "safe concurrent source"))["id"]
    client = chat_auth.client
    root = f"{ROOT}/{chat}/pins"
    pinned, removed = await asyncio.gather(
        client.put(f"{root}/{message_id}", headers=keyed(bob)),
        client.delete(f"{ROOT}/{chat}/messages/{message_id}", headers=keyed(alice)),
    )
    assert pinned.status_code in {204, 404}, pinned.text
    assert removed.status_code == 204, removed.text
    assert (await client.get(root, headers=bob.headers)).json()["items"] == []
