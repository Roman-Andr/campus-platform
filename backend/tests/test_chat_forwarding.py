"""Normal HTTP paths for forwarding in the isolated PG/Redis fixture."""

import asyncio
from datetime import timedelta
from uuid import uuid4

import pytest
import time_machine

from campus.core import clock
from tests.test_chat import ROOT, account, chat_auth, create_chat, send_message
from tests.test_chat_document_delivery import fake_objects, stage
from tests.test_chat_retention import add_chat_file
from tests.test_identity import Auth
from tests.test_profile import Account

__all__ = ["chat_auth", "fake_objects"]


def keyed(actor: Account) -> dict[str, str]:
    return {**actor.headers, "Idempotency-Key": str(uuid4())}


async def test_exact_plain_preview_and_single_destination_delivery(
    chat_auth: Auth,
) -> None:
    alice = await account(chat_auth, "forward-alice@university.example")
    bob = await account(chat_auth, "forward-bob@university.example")
    carol = await account(chat_auth, "forward-carol@university.example")
    source = (await create_chat(alice, bob)).json()["id"]
    destination = (await create_chat(alice, carol)).json()["id"]
    original = await send_message(bob, source, "Снова встречаемся в библиотеке")
    assert original.status_code == 201, original.text
    client = chat_auth.client
    fields = {"source_chat_id": source, "source_message_id": original.json()["id"]}
    preview_url = f"{ROOT}/{destination}/forward-preview"
    send_url = f"{ROOT}/{destination}/forwards"
    missing_key = await client.post(preview_url, headers=alice.headers, json=fields)
    assert missing_key.status_code == 400, missing_key.text
    assert missing_key.json()["code"] == "idempotency_key_missing"
    denied = await client.post(preview_url, headers=keyed(carol), json=fields)
    assert denied.status_code == 404
    preview = await client.post(preview_url, headers=keyed(alice), json=fields)
    assert preview.status_code == 200, preview.text
    assert preview.headers["Cache-Control"] == "private, no-store"
    assert preview.json()["text"] == original.json()["text"]
    assert set(preview.json()) == {"text", "proof", "expires_at"}
    body = {**fields, "proof": preview.json()["proof"], "client_id": str(uuid4())}
    before = await client.get(f"{ROOT}/{destination}/messages", headers=carol.headers)
    assert before.json()["items"] == []
    results = await asyncio.gather(
        client.post(send_url, headers=keyed(alice), json=body),
        client.post(send_url, headers=keyed(alice), json=body),
    )
    assert sorted(result.status_code for result in results) == [200, 201]
    assert results[0].json() == results[1].json()
    assert set(results[0].json()) == {"id", "chat_id", "sequence"}
    delivered = await client.get(
        f"{ROOT}/{destination}/messages", headers=carol.headers
    )
    assert delivered.status_code == 200, delivered.text
    [row] = delivered.json()["items"]
    assert row["id"] == results[0].json()["id"]
    assert row["forwarded"] is True
    assert row["sender_id"] == alice.tokens["user"]["id"]
    assert row["text"] == original.json()["text"]
    assert row["reply_to_id"] is None
    assert not row["photo_ids"]
    assert not row["documents"]
    assert source not in delivered.text
    assert original.json()["id"] not in delivered.text
    assert bob.tokens["user"]["id"] not in delivered.text


async def test_preview_change_expiry_and_leave_on_keyed_repeat(chat_auth: Auth) -> None:
    alice = await account(chat_auth, "forward-replay@university.example")
    bob = await account(chat_auth, "forward-author@university.example")
    carol = await account(chat_auth, "forward-reader@university.example")
    source = (await create_chat(alice, bob)).json()["id"]
    destination = (await create_chat(alice, carol)).json()["id"]
    original = await send_message(bob, source, "Remaining original text")
    assert original.status_code == 201, original.text
    message_id = original.json()["id"]
    fields = {"source_chat_id": source, "source_message_id": message_id}
    client = chat_auth.client
    preview_url = f"{ROOT}/{destination}/forward-preview"
    send_url = f"{ROOT}/{destination}/forwards"
    preview_headers = keyed(alice)
    preview = await client.post(preview_url, headers=preview_headers, json=fields)
    assert preview.status_code == 200, preview.text
    body = {**fields, "proof": preview.json()["proof"], "client_id": str(uuid4())}
    changed = await client.patch(
        f"{ROOT}/{source}/messages/{message_id}",
        headers=keyed(bob),
        json={"text": "Changed original text"},
    )
    assert changed.status_code == 200, changed.text
    denied = await client.post(send_url, headers=keyed(alice), json=body)
    assert denied.status_code == 409, denied.text
    assert denied.json()["code"] == "chat_forward_stale"
    # Request UUID is required for the POST but preview payloads never replay.
    preview = await client.post(preview_url, headers=preview_headers, json=fields)
    assert preview.status_code == 200, preview.text
    assert preview.json()["text"] == "Changed original text"
    assert preview.json()["proof"] != body["proof"]
    assert "Idempotent-Replayed" not in preview.headers
    body["proof"] = preview.json()["proof"]
    with time_machine.travel(clock.now() + timedelta(minutes=6), tick=False):
        expired = await client.post(send_url, headers=keyed(alice), json=body)
        assert expired.status_code == 409, expired.text
    key = keyed(alice)
    sent = await client.post(send_url, headers=key, json=body)
    assert sent.status_code == 201, sent.text
    repeated = await client.post(send_url, headers=key, json=body)
    assert repeated.status_code == 201, repeated.text
    assert repeated.json() == sent.json()
    left = await client.delete(f"{ROOT}/{source}/membership", headers=keyed(alice))
    assert left.status_code == 204, left.text
    revoked = await client.post(preview_url, headers=preview_headers, json=fields)
    assert revoked.status_code == 404, revoked.text
    assert "Changed original text" not in revoked.text
    assert body["proof"] not in revoked.text
    repeated = await client.post(send_url, headers=key, json=body)
    assert repeated.status_code == 404, repeated.text
    delivered = await client.get(
        f"{ROOT}/{destination}/messages", headers=carol.headers
    )
    assert len(delivered.json()["items"]) == 1


async def test_link_or_quote_is_not_silently_stripped(chat_auth: Auth) -> None:
    alice = await account(chat_auth, "forward-filter@university.example")
    bob = await account(chat_auth, "forward-filter-peer@university.example")
    carol = await account(chat_auth, "forward-filter-target@university.example")
    source = (await create_chat(alice, bob)).json()["id"]
    destination = (await create_chat(alice, carol)).json()["id"]
    client = chat_auth.client
    link = await send_message(bob, source, "https://example.invalid/resource?private=1")
    assert link.status_code == 201, link.text
    quoted = await client.post(
        f"{ROOT}/{source}/messages",
        headers=keyed(bob),
        json={
            "client_id": str(uuid4()),
            "text": "Do not silently remove the quoted original",
            "reply_to_id": link.json()["id"],
        },
    )
    assert quoted.status_code == 201, quoted.text
    for original in (link, quoted):
        denied = await client.post(
            f"{ROOT}/{destination}/forward-preview",
            headers=keyed(alice),
            json={
                "source_chat_id": source,
                "source_message_id": original.json()["id"],
            },
        )
        assert denied.status_code == 422, denied.text
        assert denied.json()["code"] == "chat_forward_unsupported"
        assert "private=1" not in denied.text


@pytest.mark.parametrize("document", [False, True])
async def test_attachment_source_must_be_refused_whole(
    chat_auth: Auth, fake_objects: dict[str, bytes], document: bool
) -> None:
    alice = await account(chat_auth, "forward-attached-reader@university.example")
    bob = await account(chat_auth, "forward-attached-author@university.example")
    carol = await account(chat_auth, "forward-attached-recipient@university.example")
    source = (await create_chat(alice, bob)).json()["id"]
    destination = (await create_chat(alice, carol)).json()["id"]
    root = f"{ROOT}/{source}"
    if document:
        private = await stage(bob, root, "private.txt", b"synthetic private document")
        attachments = {"document_ids": [private]}
        assert fake_objects
    else:
        photo = await add_chat_file(chat_auth, source, bob.tokens["user"]["id"])
        attachments = {"photo_ids": [str(photo.id)]}
    client = chat_auth.client
    original = await client.post(
        f"{root}/messages",
        headers=keyed(bob),
        json={
            "client_id": str(uuid4()),
            "text": "Text and an attachment, together",
            **attachments,
        },
    )
    assert original.status_code == 201, original.text
    rejected = await client.post(
        f"{ROOT}/{destination}/forward-preview",
        headers=keyed(alice),
        json={"source_chat_id": source, "source_message_id": original.json()["id"]},
    )
    assert rejected.status_code == 422, rejected.text
    assert rejected.json()["code"] == "chat_forward_unsupported"
    assert "Text and an attachment" not in rejected.text
    assert "private.txt" not in rejected.text
    delivered = await client.get(
        f"{ROOT}/{destination}/messages", headers=carol.headers
    )
    assert delivered.status_code == 200, delivered.text
    assert delivered.json()["items"] == []
