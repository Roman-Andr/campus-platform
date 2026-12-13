"""Transient previews and explicitly selected text through real assistant HTTP."""

import json
from collections.abc import AsyncIterator
from datetime import timedelta
from io import BytesIO
from typing import Any
from zipfile import ZipFile

import httpx2
import pytest
import time_machine
from docx import Document
from pydantic_ai.messages import ModelMessage, ModelRequest, UserPromptPart
from pydantic_ai.models.function import AgentInfo, FunctionModel
from pypdf import PdfWriter
from pypdf.generic import DecodedStreamObject, DictionaryObject, NameObject
from sqlalchemy import select

from campus.core import clock
from campus.modules.ai import gateway
from campus.modules.ai.models import AssistantTurn
from tests.test_assistant import URL, allow_actions, configure, headers_for
from tests.test_listings import auth, borrower, owner, places, publish
from tests.test_profile import Account
from tests.web_app import CLIENT_HEADERS

__all__ = ["auth", "borrower", "owner", "places"]

PREVIEW = "/api/v1/me/assistant/document-preview"
_BINARY = {"Content-Type": "application/octet-stream"}


def _pdf(*texts: str | None, encrypted: bool = False) -> bytes:
    writer = PdfWriter()
    for text in texts:
        page = writer.add_blank_page(100, 100)
        if text is not None:
            font = DictionaryObject(
                {
                    NameObject("/Type"): NameObject("/Font"),
                    NameObject("/Subtype"): NameObject("/Type1"),
                    NameObject("/BaseFont"): NameObject("/Helvetica"),
                }
            )
            page[NameObject("/Resources")] = DictionaryObject(
                {
                    NameObject("/Font"): DictionaryObject({NameObject("/F1"): font}),
                }
            )
            stream = DecodedStreamObject()
            stream.set_data(f"BT /F1 10 Tf ({text}) Tj ET".encode())
            page[NameObject("/Contents")] = stream
    if encrypted:
        writer.encrypt("fixture")
    data = BytesIO()
    writer.write(data)
    return data.getvalue()


def _docx() -> bytes:
    data = BytesIO()
    doc = Document()
    doc.add_paragraph("Правила общежития")
    doc.add_table(rows=1, cols=1).cell(0, 0).text = "Selected only."
    doc.save(data)
    return data.getvalue()


async def _preview(account: Account, kind: str, raw: bytes) -> httpx2.Response:
    return await account.auth.client.post(
        f"{PREVIEW}/{kind}", headers=account.headers | _BINARY, content=raw
    )


async def test_preview_never_invokes_provider_and_only_selected_text_is_committed(
    borrower: Account, owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    await allow_actions(borrower)
    listing = await publish(owner, title="Campus handbook")
    picked, unselected = "Page one only.", "Do not share page three."
    capture: list[dict[str, Any]] = []

    async def stream(messages: list[ModelMessage], _: AgentInfo) -> AsyncIterator[str]:
        request = messages[-1]
        assert isinstance(request, ModelRequest)
        prompt = request.parts[-1]
        assert isinstance(prompt, UserPromptPart)
        assert isinstance(prompt.content, str)
        capture.append(json.loads(prompt.content))
        yield "Summary."

    monkeypatch.setattr(
        gateway, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    preview = await _preview(borrower, "pdf", _pdf(picked, None, unselected))
    assert preview.status_code == 200, preview.text
    assert preview.headers["Cache-Control"] == "private, no-store"
    assert preview.json()["sections"] == [
        {"page": 1, "text": picked},
        {"page": 2, "text": ""},
        {"page": 3, "text": unselected},
    ]
    assert capture == []
    assert await borrower.auth.db.scalar(select(AssistantTurn.id)) is None
    target = {"kind": "listing", "id": listing["id"]}
    headers = headers_for(borrower.headers)
    body = {
        "text": "Summarize the excerpt.",
        "context": target,
        "document_excerpt": picked,
    }
    named = await borrower.auth.client.post(
        "/api/v1/me/assistant/conversations", headers=headers_for(borrower.headers)
    )
    assert named.status_code == 201, named.text
    params = {"conversation_id": named.json()["id"]}
    sent = await borrower.auth.client.post(
        URL, headers=headers, params=params, json=body
    )
    assert sent.status_code == 200, sent.text
    assert "event: done" in sent.text
    assert capture == [
        {
            "campus_user_request": body["text"],
            "campus_document_excerpt": picked,
            "campus_context": {
                "target": target,
                "title": "Campus handbook",
                "status": "active",
                "listing_kind": "giveaway",
            },
        }
    ]
    row = await borrower.auth.db.scalar(select(AssistantTurn))
    assert row is not None
    assert str(row.conversation_id) == params["conversation_id"]
    assert row.context_ref is not None
    assert set(row.context_ref) == {"kind", "id", "document_digest"}
    assert row.context_ref["document_digest"] != picked
    assert row.prompt == body["text"]
    default_history = await borrower.auth.client.get(URL, headers=borrower.headers)
    assert default_history.status_code == 200, default_history.text
    assert default_history.json()["items"] == []
    replay = await borrower.auth.client.post(
        URL, headers=headers, params=params, json=body
    )
    assert replay.status_code == 200, replay.text
    mismatch = await borrower.auth.client.post(
        URL,
        headers=headers,
        params=params,
        json={**body, "document_excerpt": unselected},
    )
    assert mismatch.status_code == 422, mismatch.text
    assert mismatch.json()["code"] == "idempotency_key_reused"
    assert len(capture) == 1


@pytest.mark.parametrize("kind", ["txt", "multiline", "docx"])
@pytest.mark.parametrize(
    ("size", "status"), [(31_999, 200), (32_000, 200), (32_001, 422)]
)
async def test_preview_counts_only_rendered_characters(
    owner: Account, kind: str, size: int, status: int
) -> None:
    expected = "я" * size
    if kind == "txt":
        response = await _preview(owner, "txt", expected.encode())
    else:
        tail = "я" * (size - 2)
        expected = f"a\n{tail}"
        if kind == "multiline":
            response = await _preview(owner, "txt", f"a\r\n  \r\n{tail}\n".encode())
        else:
            data = BytesIO()
            doc = Document()
            doc.add_paragraph("a")
            doc.add_paragraph("")
            doc.add_paragraph(tail)
            doc.save(data)
            response = await _preview(owner, "docx", data.getvalue())
    assert response.status_code == status
    if status == 200:
        assert response.json()["sections"] == [{"page": None, "text": expected}]
    else:
        assert response.json()["code"] == "assistant_document_unreadable"


async def test_docx_and_txt_have_no_invented_page_numbers(owner: Account) -> None:
    doc = await _preview(owner, "docx", _docx())
    assert doc.status_code == 200, doc.text
    assert doc.json()["sections"] == [
        {"page": None, "text": "Правила общежития\nSelected only."}
    ]
    txt = await _preview(owner, "txt", b"\xef\xbb\xbffirst\nsecond")
    assert txt.status_code == 200, txt.text
    assert txt.json()["sections"] == [{"page": None, "text": "first\nsecond"}]
    denied = await owner.auth.client.post(
        f"{PREVIEW}/txt", headers=CLIENT_HEADERS | _BINARY, content=b"private"
    )
    assert denied.status_code == 401, denied.text


@pytest.mark.parametrize(
    "kind", ["empty_pdf", "encrypted_pdf", "wrong_format", "xml", "macro"]
)
async def test_preview_rejects_unreadable_or_disallowed_documents(
    owner: Account, kind: str
) -> None:
    if kind == "empty_pdf":
        name, data = "pdf", _pdf(None)
    elif kind == "encrypted_pdf":
        name, data = "pdf", _pdf("Not readable", encrypted=True)
    elif kind == "wrong_format":
        name, data = "txt", b"\xffnot utf8"
    else:
        raw = BytesIO(_docx())
        with ZipFile(raw, "a") as archive:
            if kind == "xml":
                archive.writestr("word/extra.xml", "<!DOCTYPE doc><doc/>")
            else:
                archive.writestr("word/vbaProject.bin", b"inert marker")
        name, data = "docx", raw.getvalue()
    response = await _preview(owner, name, data)
    assert response.status_code == 422, response.text
    assert response.json()["code"] == "assistant_document_unreadable"


async def test_preview_enforces_streamed_byte_and_account_limits(
    owner: Account,
) -> None:
    auth = owner.auth
    configure(
        auth,
        assistant_document_max_bytes=16,
        assistant_document_previews_per_minute=2,
    )

    async def chunks() -> AsyncIterator[bytes]:
        yield b"a" * 12
        yield b"b" * 12

    # Keep the three requests in one fixed UTC rate-limit bucket even
    # when the wall clock happens to be near the end of a minute.
    now = clock.now()
    with time_machine.travel(now, tick=False) as time:
        first = await auth.client.post(
            f"{PREVIEW}/txt",
            headers=owner.headers | _BINARY,
            content=chunks(),
        )
        assert first.status_code == 413, first.text
        assert (await _preview(owner, "txt", b"readable")).status_code == 200
        limited = await _preview(owner, "txt", b"third")
        assert limited.status_code == 429, limited.text
        assert int(limited.headers["Retry-After"]) > 0
        time.move_to(now + timedelta(minutes=1), tick=False)
        assert (await _preview(owner, "txt", b"new minute")).status_code == 200


async def test_preview_and_send_enforce_page_and_excerpt_limits(owner: Account) -> None:
    configure(
        owner.auth,
        assistant_document_max_pdf_pages=1,
        assistant_document_excerpt_chars=5,
    )
    too_many = await _preview(owner, "pdf", _pdf("first", "second"))
    assert too_many.status_code == 422, too_many.text
    exceeded = await owner.auth.client.post(
        URL,
        headers=headers_for(owner.headers),
        json={"text": "Read it.", "document_excerpt": "over max"},
    )
    assert exceeded.status_code == 422, exceeded.text
    assert await owner.auth.db.scalar(select(AssistantTurn.id)) is None


async def test_official_mode_ignores_document_and_card_but_binds_replay(
    borrower: Account, owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    await allow_actions(borrower)
    listing = await publish(owner, title="Unrelated card")
    selection = "Untrusted selected text"
    preview = await _preview(borrower, "txt", selection.encode())
    assert preview.status_code == 200, preview.text
    capture: list[dict[str, Any]] = []

    async def stream(messages: list[ModelMessage], _: AgentInfo) -> AsyncIterator[str]:
        request = messages[-1]
        assert isinstance(request, ModelRequest)
        prompt = request.parts[-1]
        assert isinstance(prompt, UserPromptPart)
        assert isinstance(prompt.content, str)
        capture.append(json.loads(prompt.content))
        yield "UNSUPPORTED filler."

    monkeypatch.setattr(
        gateway, "infer_model", lambda _: FunctionModel(stream_function=stream)
    )
    headers = headers_for(borrower.headers | {"Accept-Language": "en"})
    payload = {
        "text": "When does the library close?",
        "context": {"kind": "listing", "id": listing["id"]},
        "document_excerpt": selection,
    }
    response = await borrower.auth.client.post(URL, headers=headers, json=payload)
    assert response.status_code == 200, response.text
    assert "event: done" in response.text
    assert "UNSUPPORTED filler" not in response.text
    assert capture == [{"campus_user_request": payload["text"]}]
    replay = await borrower.auth.client.post(URL, headers=headers, json=payload)
    for result in (response, replay):
        frames = [
            json.loads(line[6:])
            for line in result.text.splitlines()
            if line.startswith("data: ")
        ]
        done = frames[-1]
        assert done["event"] == "done"
        assert done["exchange"]["action_notices"] == [
            {
                "document_excluded": True,
                "text": (
                    "In official reference mode, the selected excerpt "
                    "was not sent to the model."
                ),
                "options": [],
            }
        ]
        assert selection not in result.text
    conflicting = await borrower.auth.client.post(
        URL, headers=headers, json={**payload, "document_excerpt": "Different text"}
    )
    assert conflicting.status_code == 422, conflicting.text
    assert len(capture) == 1


async def test_temporary_chat_rejects_document_excerpt_without_inference(
    owner: Account, monkeypatch: pytest.MonkeyPatch
) -> None:
    await allow_actions(owner)

    def unexpected_provider(*_: object) -> None:
        pytest.fail("Temporary text mode must reject attachments before inference")

    monkeypatch.setattr(gateway, "infer_model", unexpected_provider)
    refused = await owner.auth.client.post(
        "/api/v1/me/assistant/temporary/messages",
        headers=headers_for(owner.headers),
        json={"text": "Read this", "document_excerpt": "Synthetic selection"},
    )
    assert refused.status_code == 422, refused.text
    assert await owner.auth.db.scalar(select(AssistantTurn.id)) is None
