"""Shared media/links use ordinary chat membership and current history."""

from datetime import timedelta
from typing import Any
from uuid import UUID, uuid4

import pytest
import time_machine
from sqlalchemy import update
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from campus.core import clock
from campus.core.web.pagination import PageParams
from campus.core.web.problems import ProblemError
from campus.modules.chat import shared
from campus.modules.chat.models import Chat, ChatMember, ChatMessage
from campus.modules.chat.retention import archive_messages
from campus.modules.chat.service import post_message
from campus.modules.files import File
from tests.test_chat import ROOT, account, bearer, chat_auth, create_chat, send_message
from tests.test_chat_retention import sessions

__all__ = ["chat_auth", "sessions"]


async def test_links_windows_scope_edits_and_archive(
    chat_auth: Any, sessions: async_sessionmaker[AsyncSession]
) -> None:
    alice = await account(chat_auth, "alice@university.example")
    bob = await account(chat_auth, "bob@university.example")
    other = await account(chat_auth, "other@university.example")
    chat_id = UUID((await create_chat(alice, bob)).json()["id"])
    other_chat = UUID((await create_chat(alice, other)).json()["id"])
    alice_id = UUID(alice.tokens["user"]["id"])
    bob_id = UUID(bob.tokens["user"]["id"])
    other_id = UUID(other.tokens["user"]["id"])
    with time_machine.travel(clock.now() - timedelta(days=400), tick=False):
        archived, created = await post_message(
            chat_auth.db,
            chat_id=chat_id,
            sender_id=alice_id,
            client_id=uuid4(),
            text="https://links.invalid/older",
            settings=chat_auth.settings,
        )
        assert created
        await chat_auth.db.commit()
        old_id = archived.id
    for caption in ("no matches", "https://links.invalid/class?q=private#notes"):
        sent = await send_message(alice, str(chat_id), caption)
        assert sent.status_code == 201, sent.text
    message_id = UUID(sent.json()["id"])
    assert (await archive_messages(sessions, chat_auth.settings))["archived"] == 1

    async def page(
        cursor: str | None = None,
        *,
        viewer: UUID = alice_id,
        source: UUID = chat_id,
        q: str = "links.invalid",
        section: shared.SharedSection = "links",
    ) -> shared.Page[shared.ChatSharedMessage]:
        return await shared.shared_page(
            chat_auth.db,
            chat_auth.settings,
            chat_id=source,
            user_id=viewer,
            section=section,
            page=PageParams(size=1, cursor=cursor),
            q=q,
        )

    first = await page()
    (item,) = first.items
    assert (item.chat_id, item.message_id, item.sequence) == (chat_id, message_id, 3)
    assert item.link_labels == ["https://links.invalid/class"]
    assert not item.photo_ids
    assert first.next_page is not None
    for kwargs in (
        {"viewer": bob_id},
        {"source": other_chat},
        {"q": "different"},
        {"section": "media"},
    ):
        with pytest.raises(ProblemError) as invalid:
            await page(first.next_page, **kwargs)
        assert invalid.value.problem_type.code == "invalid_cursor"
    with pytest.raises(ProblemError) as invalid:
        await page(first.next_page + "0")
    assert invalid.value.problem_type.code == "invalid_cursor"
    with pytest.raises(ProblemError) as forbidden:
        await page(first.next_page, viewer=other_id)
    assert forbidden.value.problem_type.code == "chat_not_found"

    middle = await page(first.next_page, q=" LINKS.INVALID  ")
    assert middle.items == []
    assert middle.next_page is not None
    last = await page(middle.next_page)
    assert [(item.message_id, item.sequence) for item in last.items] == [(old_id, 1)]
    assert last.next_page is None

    await chat_auth.db.execute(
        update(ChatMessage)
        .where(ChatMessage.id == message_id)
        .values(deleted_at=clock.now())
    )
    await chat_auth.db.commit()
    assert (await page()).items == []


async def test_media_filters_purpose_scope_readiness_and_position(
    chat_auth: Any,
) -> None:
    alice = await account(chat_auth, "alice@university.example")
    bob = await account(chat_auth, "bob@university.example")
    chat_id = UUID((await create_chat(alice, bob)).json()["id"])
    sent = await send_message(alice, str(chat_id), "График")
    assert sent.status_code == 201, sent.text
    message_id = UUID(sent.json()["id"])
    alice_id = UUID(alice.tokens["user"]["id"])
    now = clock.now()
    files = []
    for position, status, purpose in (
        (2, "ready", "chat_photo"),
        (1, "ready", "chat_photo"),
        (0, "pending", "chat_photo"),
        (3, "ready", "listing_photo"),
    ):
        item = File(
            id=uuid4(),
            owner_id=alice_id,
            purpose=purpose,
            status=status,
            key=f"synthetic/{uuid4()}",
            upload_expires_at=now,
            expires_at=now,
            chat_id=chat_id,
            message_id=message_id,
            message_position=position,
        )
        files.append(item)
    chat_auth.db.add_all(files)
    await chat_auth.db.commit()

    result = await shared.shared_page(
        chat_auth.db,
        chat_auth.settings,
        chat_id=chat_id,
        user_id=alice_id,
        section="media",
        page=PageParams(size=20),
        q="гРАФ",
    )
    (item,) = result.items
    assert item.message_id == message_id
    assert item.photo_ids == [files[1].id, files[0].id]
    assert item.link_labels == []
    assert "synthetic/" not in result.model_dump_json()


async def test_leave_between_gate_and_data_select_omits_rows(
    chat_auth: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    alice = await account(chat_auth, "alice@university.example")
    bob = await account(chat_auth, "bob@university.example")
    chat_id = UUID((await create_chat(alice, bob)).json()["id"])
    user_id = UUID(bob.tokens["user"]["id"])
    sent = await send_message(alice, str(chat_id), "https://links.invalid/private")
    assert sent.status_code == 201, sent.text
    real_gate = shared.require_membership

    async def leave_after_gate(session: Any, chat: UUID, user: UUID) -> Chat:
        row = await real_gate(session, chat, user)
        await session.execute(
            update(ChatMember)
            .where(ChatMember.chat_id == chat, ChatMember.user_id == user)
            .values(left_at=clock.now())
        )
        return row

    monkeypatch.setattr(shared, "require_membership", leave_after_gate)
    with pytest.raises(ProblemError) as hidden:
        await shared.shared_page(
            chat_auth.db,
            chat_auth.settings,
            chat_id=chat_id,
            user_id=user_id,
            section="links",
            page=PageParams(size=20),
            q="",
        )
    assert hidden.value.problem_type.code == "chat_not_found"


async def test_mounted_shared_route_access_headers_and_response(chat_auth: Any) -> None:
    alice = await account(chat_auth, "alice@university.example")
    bob = await account(chat_auth, "bob@university.example")
    outsider = await account(chat_auth, "outsider@university.example")
    chat_id = (await create_chat(alice, bob)).json()["id"]
    sent = await send_message(alice, chat_id, "See https://links.invalid/one#private")
    assert sent.status_code == 201, sent.text
    path = f"{ROOT}/{chat_id}/shared/links"
    response = await alice.auth.client.get(path, headers=bearer(alice))
    assert response.status_code == 200, response.text
    assert response.headers["Cache-Control"] == "private, no-store"
    assert response.json() == {
        "items": [
            {
                "chat_id": chat_id,
                "message_id": sent.json()["id"],
                "sequence": sent.json()["sequence"],
                "photo_ids": [],
                "link_labels": ["https://links.invalid/one"],
                "documents": [],
            }
        ],
        "next_page": None,
    }
    denied = await outsider.auth.client.get(path, headers=bearer(outsider))
    assert denied.status_code == 404, denied.text
    assert denied.json()["code"] == "chat_not_found"
    hidden_section = await alice.auth.client.get(
        f"{ROOT}/{chat_id}/shared/unknown", headers=bearer(alice)
    )
    assert hidden_section.status_code == 422, hidden_section.text
