"""Saved message pointers never resurrect or disclose private dialogue."""

import asyncio
import json
from collections.abc import AsyncIterator
from datetime import timedelta
from typing import Any, cast
from uuid import UUID, uuid4

import pytest
from pydantic_ai.models.function import FunctionModel
from sqlalchemy import func, select, update

from campus.core import clock
from campus.modules.ai import gateway
from campus.modules.ai.models import AssistantBookmark, AssistantTurn
from campus.modules.files import ASSISTANT_PHOTO, File
from tests.test_ai_gateway import ready
from tests.test_assistant import URL, configure, headers_for, send
from tests.test_identity import Auth
from tests.test_identity import auth as auth  # noqa: PLC0414

BOOKMARKS = "/api/v1/me/assistant/bookmarks"
THREADS = "/api/v1/me/assistant/conversations"


async def _setup(auth: Auth, monkeypatch: pytest.MonkeyPatch) -> dict[str, str]:
    configure(auth)

    async def offline_response(*_: object) -> AsyncIterator[str]:
        yield "A completed answer with a private internal redaction fixture."

    monkeypatch.setattr(
        gateway,
        "infer_model",
        lambda _: FunctionModel(stream_function=offline_response),
    )
    _, headers = await ready(auth)
    return headers


async def _save(
    auth: Auth,
    headers: dict[str, str],
    turn_id: str,
    part: str,
    label: str | None = None,
) -> dict[str, Any]:
    response = await auth.client.put(
        f"{BOOKMARKS}/{turn_id}/{part}",
        json={"label": label},
        headers=headers_for(headers),
    )
    assert response.status_code == 200, response.text
    assert response.headers["cache-control"] == "private, no-store"
    return cast("dict[str, Any]", response.json())


async def _list(auth: Auth, headers: dict[str, str]) -> list[dict[str, Any]]:
    response = await auth.client.get(BOOKMARKS, headers=headers)
    assert response.status_code == 200, response.text
    assert response.headers["cache-control"] == "private, no-store"
    return cast("list[dict[str, Any]]", response.json()["items"])


async def test_bookmarks_are_global_owner_only_pointers_and_rename_without_duplicates(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    headers = await _setup(auth, monkeypatch)
    _, other = await ready(auth, email="saved-other@university.example")
    turn = (await send(auth, "Private prompt", headers_for(headers)))[-1]["exchange"]
    turn_id = turn["id"]
    prompt, answer = await asyncio.gather(
        _save(auth, headers, turn_id, "prompt", "  Мой запрос  "),
        _save(auth, headers, turn_id, "answer", "Keep"),
    )
    assert prompt["label"] == "Мой запрос"
    assert answer["label"] == "Keep"
    assert prompt["id"] != answer["id"]
    assert set(prompt) == {
        "id",
        "conversation_id",
        "turn_id",
        "part",
        "label",
        "created_at",
    }

    copies = await asyncio.gather(
        _save(auth, headers, turn_id, "answer"),
        _save(auth, headers, turn_id, "answer"),
    )
    assert list(copies) == [answer, answer]
    renamed = await _save(auth, headers, turn_id, "answer", "Renamed")
    assert renamed["id"] == answer["id"]
    assert renamed["label"] == "Renamed"
    reset = await _save(auth, headers, turn_id, "answer", " ")
    assert reset["id"] == answer["id"]
    assert reset["label"] is None

    invisible = await auth.client.put(
        f"{BOOKMARKS}/{turn_id}/prompt",
        json={"label": "Foreign"},
        headers=headers_for(other),
    )
    assert invisible.status_code == 404
    assert await _list(auth, other) == []
    foreign_remove = await auth.client.delete(
        f"{BOOKMARKS}/{turn_id}/prompt", headers=headers_for(other)
    )
    assert foreign_remove.status_code == 204
    assert len(await _list(auth, headers)) == 2

    response = await auth.client.get(BOOKMARKS, headers=headers, params={"size": 1})
    page = response.json()
    assert response.status_code == 200
    assert len(page["items"]) == 1
    cursor = page["next_page"]
    assert cursor is not None
    other_page = await auth.client.get(
        BOOKMARKS, headers=other, params={"cursor": cursor}
    )
    assert other_page.status_code == 400
    next_page = await auth.client.get(
        BOOKMARKS, headers=headers, params={"cursor": cursor, "size": 1}
    )
    assert next_page.status_code == 200
    assert {page["items"][0]["id"], next_page.json()["items"][0]["id"]} == {
        prompt["id"],
        answer["id"],
    }

    for _ in range(2):
        removed = await auth.client.delete(
            f"{BOOKMARKS}/{turn_id}/prompt", headers=headers_for(headers)
        )
        assert removed.status_code == 204
    assert [item["part"] for item in await _list(auth, headers)] == ["answer"]
    retained = (await auth.client.get(URL, headers=headers)).json()["items"]
    assert [item["id"] for item in retained] == [turn_id]


async def test_expired_deleted_and_nonretained_messages_are_not_bookmarkable(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    headers = await _setup(auth, monkeypatch)
    created = await auth.client.post(THREADS, headers=headers_for(headers))
    assert created.status_code == 201
    conversation_id = created.json()["id"]
    sent = await auth.client.post(
        URL,
        params={"conversation_id": conversation_id},
        json={"text": "One private conversation"},
        headers=headers_for(headers),
    )
    assert sent.status_code == 200
    terminal = [
        json.loads(line[6:])
        for line in sent.text.splitlines()
        if line.startswith("data: ")
    ][-1]
    assert terminal["event"] == "done"
    threaded_turn = terminal["exchange"]["id"]
    assert (await _save(auth, headers, threaded_turn, "answer"))[
        "conversation_id"
    ] == conversation_id

    original = (await send(auth, "Private default conversation", headers_for(headers)))[
        -1
    ]
    expired_turn = original["exchange"]["id"]
    default_bookmark = await _save(auth, headers, expired_turn, "prompt")
    for scope, target in (
        (conversation_id, expired_turn),
        (default_bookmark["conversation_id"], threaded_turn),
    ):
        wrong_thread = await auth.client.get(
            URL, params={"conversation_id": scope, "anchor": target}, headers=headers
        )
        assert wrong_thread.status_code == 404
    source = await auth.client.get(
        URL,
        params={"conversation_id": conversation_id, "anchor": threaded_turn},
        headers=headers,
    )
    assert source.status_code == 200
    assert source.json()["items"][0]["id"] == threaded_turn
    async with auth.app.state.session_factory.begin() as session:
        await session.execute(
            update(AssistantTurn)
            .where(AssistantTurn.id == UUID(expired_turn))
            .values(
                created_at=clock.now()
                - auth.settings.assistant_history_retention
                - timedelta(seconds=1)
            )
        )
    assert [item["conversation_id"] for item in await _list(auth, headers)] == [
        conversation_id
    ]

    deleted = await auth.client.delete(
        f"{THREADS}/{conversation_id}", headers=headers_for(headers)
    )
    assert deleted.status_code == 204
    assert await _list(auth, headers) == []
    for turn_id in (threaded_turn, expired_turn, str(uuid4())):
        denied = await auth.client.put(
            f"{BOOKMARKS}/{turn_id}/prompt",
            json={},
            headers=headers_for(headers),
        )
        assert denied.status_code == 404

    # Database cascade removes all parts even if a pointer was hidden before GC.
    async with auth.app.state.session_factory.begin() as session:
        assert (
            await session.scalar(select(func.count()).select_from(AssistantBookmark))
            == 1
        )
        expired = await session.get(AssistantTurn, UUID(expired_turn))
        assert expired is not None
        await session.delete(expired)
        await session.flush()
        assert (
            await session.scalar(select(func.count()).select_from(AssistantBookmark))
            == 0
        )


async def test_only_the_prompt_of_a_photo_only_turn_can_be_bookmarked(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    headers = await _setup(auth, monkeypatch)
    turn = (await send(auth, "Photo-only fixture", headers_for(headers)))[-1][
        "exchange"
    ]
    turn_id = turn["id"]
    await _save(auth, headers, turn_id, "answer")
    async with auth.app.state.session_factory.begin() as session:
        record = await session.get(AssistantTurn, UUID(turn_id))
        assert record is not None
        record.answer = "  \t "
    assert await _list(auth, headers) == []
    no_reply = await auth.client.put(
        f"{BOOKMARKS}/{turn_id}/answer", json={}, headers=headers_for(headers)
    )
    assert no_reply.status_code == 404
    photo_id = uuid4()
    async with auth.app.state.session_factory.begin() as session:
        record = await session.get(AssistantTurn, UUID(turn_id))
        assert record is not None
        record.prompt = ""
        record.photo_ids = [photo_id]
    no_photo = await auth.client.put(
        f"{BOOKMARKS}/{turn_id}/prompt", json={}, headers=headers_for(headers)
    )
    assert no_photo.status_code == 404
    async with auth.app.state.session_factory.begin() as session:
        record = await session.get(AssistantTurn, UUID(turn_id))
        assert record is not None
        session.add(
            File(
                id=photo_id,
                owner_id=record.user_id,
                purpose=ASSISTANT_PHOTO,
                key=f"synthetic/{uuid4()}",
                status="ready",
                upload_expires_at=clock.now(),
                expires_at=clock.now() + timedelta(hours=1),
            )
        )
    await _save(auth, headers, turn_id, "prompt")
    assert [row["part"] for row in await _list(auth, headers)] == ["prompt"]
    async with auth.app.state.session_factory.begin() as session:
        photo = await session.get(File, photo_id)
        assert photo is not None
        photo.expires_at = clock.now() - timedelta(seconds=1)
    assert await _list(auth, headers) == []


async def test_bookmarks_page_tied_times_and_owner_cursor(
    auth: Auth, monkeypatch: pytest.MonkeyPatch
) -> None:
    headers = await _setup(auth, monkeypatch)
    _, other = await ready(auth, email="bookmarks-page-peer@university.example")
    rows = []
    for number in range(3):
        turn = (await send(auth, f"Pagination fixture {number}", headers_for(headers)))[
            -1
        ]["exchange"]
        rows.append(await _save(auth, headers, turn["id"], "prompt"))
        if number:
            rows.append(await _save(auth, headers, turn["id"], "answer"))
    peer_turn = (await send(auth, "Peer bookmark", headers_for(other)))[-1]["exchange"]
    peer = await _save(auth, other, peer_turn["id"], "prompt")
    tied_ids = sorted((UUID(row["id"]) for row in rows[1:]), reverse=True)
    instant = clock.now()
    async with auth.app.state.session_factory.begin() as session:
        await session.execute(
            update(AssistantBookmark)
            .where(AssistantBookmark.id.in_(tied_ids))
            .values(created_at=instant)
        )
        await session.execute(
            update(AssistantBookmark)
            .where(AssistantBookmark.id == UUID(rows[0]["id"]))
            .values(created_at=instant - timedelta(seconds=1))
        )
    seen: list[str] = []
    cursor: str | None = None
    for expected_size in (2, 2, 1):
        params: dict[str, str | int] = {"size": 2}
        if cursor is not None:
            params["cursor"] = cursor
        response = await auth.client.get(BOOKMARKS, headers=headers, params=params)
        assert response.status_code == 200, response.text
        assert response.headers["cache-control"] == "private, no-store"
        page = response.json()
        assert len(page["items"]) == expected_size
        seen += [item["id"] for item in page["items"]]
        cursor = page["next_page"]
        if len(seen) == 2:
            assert cursor
            foreign = await auth.client.get(
                BOOKMARKS, headers=other, params={"cursor": cursor, "size": 2}
            )
            assert foreign.status_code == 400
    assert cursor is None
    assert seen == [*(str(item) for item in tied_ids), rows[0]["id"]]
    assert await _list(auth, other) == [peer]
