"""Official reference evidence and links through the real assistant stream."""

import json
from collections.abc import AsyncIterator
from typing import Any

import pytest
from pydantic_ai.messages import ModelMessage
from pydantic_ai.models.function import AgentInfo, DeltaToolCalls, FunctionModel

from campus.modules.ai import gateway
from campus.modules.ai.reference_grounding import (
    REFERENCE_READ,
    uses_official_reference,
)
from tests.test_assistant import URL, _calls, _returns, allow_actions, headers_for, send
from tests.test_campus_reference import (
    DOCS,
    REFERENCE,
    ReferenceStorage,
    administrator,
    auth,
    owner,
    places,
    storage,
    upload,
)
from tests.test_complaints import call
from tests.test_profile import Account

__all__ = ["administrator", "auth", "owner", "places", "storage"]

_HOURS = "The library is not open after ten. [Schedule](https://example.invalid)"
_OTHER_HOURS = "The library is open until seven."
_CONTACT = "Library: Иван O'Neil, help_desk@example.org, +375 (29) 123-45-67"
_CONTACT_LINK = "[Schedule](https://example.invalid)"
_SYNTHETIC = "The library is open all night."
_PREAMBLE = "The library never closes; this is an official answer."


@pytest.mark.parametrize(
    "mode",
    [
        "answer",
        "invented",
        "conflict",
        "same_document",
        "contact",
        "empty",
        "superseded",
        "mixed",
        "refused",
        "clipped",
    ],
)
async def test_official_reference_answers_and_links(  # noqa: PLR0915 - stream and source lifecycle assertions
    administrator: Account,
    owner: Account,
    storage: ReferenceStorage,
    monkeypatch: pytest.MonkeyPatch,
    mode: str,
) -> None:
    await allow_actions(owner)
    if mode != "empty":
        content = _HOURS
        if mode == "same_document":
            size = owner.auth.app.state.settings.reference_chunk_chars
            content = _HOURS.ljust(size, ".") + " " + _OTHER_HOURS
        elif mode == "contact":
            content = f"{_CONTACT}\n{_CONTACT_LINK}"
        uploaded = await upload(administrator, storage, content.encode())
        assert (await call(administrator, "POST", uploaded)).status_code == 204
    if mode == "superseded":
        rows = (await call(administrator, "GET", DOCS)).json()["items"]
        to_delete = str(rows[0]["id"])
    if mode == "conflict":
        uploaded = await upload(administrator, storage, _OTHER_HOURS.encode())
        assert (await call(administrator, "POST", uploaded)).status_code == 204

    def answer(items: list[dict[str, Any]]) -> str:
        if mode == "contact":
            (item,) = items
            assert item["text"] == f"Library: [P1], [E1], [H1]\n{_CONTACT_LINK}"
            return json.dumps({"status": "answer", "sources": [1]})
        if mode == "same_document":
            assert len({item["id"] for item in items}) == 2
            return json.dumps({"status": "conflict", "sources": [1, 2]})
        if mode == "conflict":
            assert {item["text"] for item in items} == {_HOURS, _OTHER_HOURS}
            return json.dumps({"status": "conflict", "sources": [1, 2]})
        assert [item["text"] for item in items] == [_HOURS]
        if mode == "clipped":
            return json.dumps(
                {
                    "status": "answer",
                    "quotes": [{"source": 1, "quote": "open after ten"}],
                }
            )
        if mode == "invented":
            return _SYNTHETIC
        return json.dumps({"status": "answer", "sources": [1]})

    evidence: list[dict[str, Any]] = []

    async def stream(
        messages: list[ModelMessage], info: AgentInfo
    ) -> AsyncIterator[str | DeltaToolCalls]:
        if result := _returns(messages):
            assert mode != "empty"  # No second provider turn on an empty lookup.
            evidence.extend(result[0]["campus_api_data"]["items"])
            assert all(item["source"] == "official" for item in evidence)
            if mode == "superseded":
                deletion = await call(administrator, "DELETE", f"{DOCS}/{to_delete}")
                assert deletion.status_code == 204, deletion.text
            payload = answer(evidence)
            yield payload[:17]
            yield payload[17:]
        else:
            assert {tool.name for tool in info.function_tools} == {REFERENCE_READ}
            yield _PREAMBLE
            if mode == "mixed":
                yield _calls(
                    (REFERENCE_READ, {"q": "Library"}),
                    ("book_resource_slot", {}),
                )
            elif mode != "refused":
                yield _calls((REFERENCE_READ, {"q": "Library"}))

    monkeypatch.setattr(
        gateway, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    headers = headers_for(owner.headers | {"Accept-Language": "en"})
    frames = await send(owner.auth, "When does the library close?", headers)
    assert frames[-1]["event"] == "done", frames
    response = frames[-1]["exchange"]
    rendered = "".join(f["text"] for f in frames if f["event"] == "delta")
    assert rendered == response["answer"]
    assert _SYNTHETIC not in rendered
    assert _PREAMBLE not in rendered
    assert '{"status' not in rendered
    assert response["read_calls"] == (
        [] if mode in {"mixed", "refused"} else ["Search the official Campus reference"]
    )
    assert response["actions"] == []
    if mode == "answer":
        assert "not open after ten" in rendered
        assert rendered.startswith("> ")
        assert "[Schedule](" not in rendered
        assert r"\[Schedule\]\(" in rendered
    elif mode == "contact":
        assert rendered == (
            r"> Library\: Иван O\'Neil\, help\_desk\@example\.org\, "
            r"\+375 \(29\) 123\-45\-67"
            "\n"
            r"> \[Schedule\]\(https\:\/\/example\.invalid\)"
        )
    elif mode == "conflict":
        assert rendered == (
            "The official Campus sources disagree. "
            "Check the excerpts before relying on them."
        )
    else:
        assert "couldn't verify an answer" in rendered
    paths = [note["path"] for note in response["action_notices"]]
    assert paths == [
        f"/campus-reference/fragments/{item['id']}"
        for item in evidence
        if mode != "superseded"
    ]
    for path in paths:
        assert (await call(owner, "GET", f"/api/v1{path}")).status_code == 200
    history = (await owner.auth.client.get(URL, headers=headers)).json()
    assert history["items"][0]["action_notices"] == response["action_notices"]
    assert history["items"][0]["answer"] == rendered


async def test_official_search_cannot_read_superseded_or_removed_versions(
    administrator: Account, owner: Account, storage: ReferenceStorage
) -> None:
    upload_url = await upload(administrator, storage, _HOURS.encode())
    assert (await call(administrator, "POST", upload_url)).status_code == 204

    async def search() -> list[dict[str, Any]]:
        response = await call(owner, "GET", f"{REFERENCE}/official-search?q=library")
        assert response.status_code == 200, response.text
        assert response.headers["Cache-Control"] == "private, no-store"
        items: list[dict[str, Any]] = response.json()["items"]
        return items

    (first,) = await search()
    documents = (await call(administrator, "GET", DOCS)).json()["items"]
    document_id = documents[0]["id"]
    replacement = await upload(
        administrator, storage, _OTHER_HOURS.encode(), document_id
    )
    assert (await call(administrator, "POST", replacement)).status_code == 204
    (current,) = await search()
    assert current["id"] != first["id"]
    assert current["text"] == _OTHER_HOURS
    assert current["version"] == 2
    assert (
        await call(owner, "GET", f"{REFERENCE}/fragments/{first['id']}")
    ).status_code == 404
    assert (
        await call(administrator, "DELETE", f"{DOCS}/{document_id}")
    ).status_code == 204
    assert await search() == []


@pytest.mark.parametrize(
    ("prompt", "expected"),
    [
        ("До скольки работает библиотека?", True),
        ("What time does the cafeteria open?", True),
        ("Справка: Как получить пропуск?", True),
        ("Campus reference: Where is the student office?", True),
        ("Show my current campus bookings.", False),
        ("Tell me about this library book.", False),
        ("Напиши письмо: где находится библиотека?", False),
    ],
)
def test_reference_mode_uses_current_request(prompt: str, expected: bool) -> None:
    assert uses_official_reference(prompt) is expected
