"""Member-scoped ordinary chat Files projection over live and archived messages."""

from datetime import timedelta
from uuid import uuid4

import pytest
from sqlalchemy.ext.asyncio import AsyncEngine

from campus.core.db import create_session_factory
from campus.core.storage import Storage
from campus.modules.chat.retention import archive_messages
from tests.test_chat import ROOT, account, chat_auth, create_chat, send_message
from tests.test_chat_document_delivery import fake_objects, keyed, send, stage
from tests.test_identity import Auth
from tests.test_profile import Account

__all__ = ["chat_auth", "fake_objects"]


async def send_docs(sender: Account, root: str, *ids: str) -> str:
    result = await send(
        sender, root, {"client_id": str(uuid4()), "text": "", "document_ids": list(ids)}
    )
    assert result.status_code == 201, result.text
    message_id: str = result.json()["id"]
    return message_id


async def test_files_lists_safe_metadata_in_source_and_attachment_order(
    chat_auth: Auth,
    fake_objects: dict[str, bytes],
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    alice = await account(chat_auth, "alice@university.example")
    bob = await account(chat_auth, "bob@university.example")
    other = await account(chat_auth, "outsider@university.example")
    room = (await create_chat(alice, bob)).json()["id"]
    foreign = (await create_chat(alice, other)).json()["id"]
    root = f"{ROOT}/{room}"
    path = f"{root}/shared/files"
    second = await stage(alice, root, "КОНСПЕКТ.txt", b"notes")
    first = await stage(alice, root, "Syllabus.txt", b"class")
    older = await send_docs(alice, root, first, second)
    newer_doc = await stage(alice, root, "Another.txt", b"later")
    newer = await send_docs(alice, root, newer_doc)
    await stage(alice, root, "Unsent.txt", b"not sent")
    foreign_id = await stage(alice, f"{ROOT}/{foreign}", "Other chat.txt", b"private")
    await send_docs(alice, f"{ROOT}/{foreign}", foreign_id)

    def deny_storage(*_args: object) -> None:
        pytest.fail("Files metadata list must not access storage or sign URLs")

    monkeypatch.setattr(Storage, "object_metadata", deny_storage)
    monkeypatch.setattr(Storage, "read_version", deny_storage)
    monkeypatch.setattr(Storage, "url", deny_storage)

    api = chat_auth.client
    response = await api.get(path, headers=bob.headers)
    assert response.status_code == 200, response.text
    assert response.headers["cache-control"] == "private, no-store"
    assert [row["message_id"] for row in response.json()["items"]] == [newer, older]
    assert response.json()["items"][1]["documents"] == [
        {
            "id": first,
            "name": "Syllabus.txt",
            "media_type": "text/plain",
            "size_bytes": 5,
        },
        {
            "id": second,
            "name": "КОНСПЕКТ.txt",
            "media_type": "text/plain",
            "size_bytes": 5,
        },
    ]
    assert foreign_id not in response.text
    assert "Unsent.txt" not in response.text
    assert (await api.get(path, headers=other.headers)).status_code == 404
    assert (await api.get(f"{root}/shared/media", headers=bob.headers)).json()[
        "items"
    ] == []
    matches = await api.get(path, params={"q": " конспект "}, headers=bob.headers)
    assert matches.status_code == 200, matches.text
    [hit] = matches.json()["items"]
    assert hit["message_id"] == older
    assert [document["id"] for document in hit["documents"]] == [second]
    assert len(fake_objects) == 5


async def test_files_cursor_crosses_gaps_and_archive_but_not_deletion_or_leave(
    chat_auth: Auth,
    fake_objects: dict[str, bytes],
) -> None:
    alice = await account(chat_auth, "alice@university.example")
    bob = await account(chat_auth, "bob@university.example")
    room = (await create_chat(alice, bob)).json()["id"]
    root = f"{ROOT}/{room}"
    path = f"{root}/shared/files"
    attached = await stage(alice, root, "Annual reports.txt", b"year")
    message = await send_docs(alice, root, attached)
    gap = await send_message(alice, room, "Reports but not a file")
    assert gap.status_code == 201, gap.text
    assert isinstance(chat_auth.db.bind, AsyncEngine)
    report = await archive_messages(
        create_session_factory(chat_auth.db.bind),
        chat_auth.settings.model_copy(
            update={"chat_message_archive_after": timedelta(0)}
        ),
    )
    assert report["archived"] == 2
    assert report["failed"] == 0
    api = chat_auth.client
    params: dict[str, int | str] = {"size": 1, "q": "REPORTS"}
    first = await api.get(path, headers=bob.headers, params=params)
    assert first.status_code == 200, first.text
    assert first.json()["items"] == []
    cursor = first.json()["next_page"]
    assert cursor is not None
    next_ = await api.get(
        path, headers=bob.headers, params={**params, "cursor": cursor}
    )
    assert next_.status_code == 200, next_.text
    assert [row["message_id"] for row in next_.json()["items"]] == [message]
    assert next_.json()["next_page"] is None
    cross_section = await api.get(
        f"{root}/shared/media", headers=bob.headers, params={**params, "cursor": cursor}
    )
    assert cross_section.status_code == 400
    assert (
        await api.delete(f"{root}/messages/{message}", headers=keyed(alice))
    ).status_code == 204
    removed = await api.get(
        path, headers=bob.headers, params={**params, "cursor": cursor}
    )
    assert removed.json() == {"items": [], "next_page": None}
    assert (
        await api.delete(f"{root}/membership", headers=keyed(bob))
    ).status_code == 204
    assert (
        await api.get(path, headers=bob.headers, params={**params, "cursor": cursor})
    ).status_code == 404
    assert (
        len(fake_objects) == 1
    )  # Deferred deletion runs through #868's existing worker.
