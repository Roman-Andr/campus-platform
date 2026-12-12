"""Reference document, source ACL, grounding and quota acceptance on PostgreSQL."""

import asyncio
from datetime import timedelta
from io import BytesIO
from typing import Any
from uuid import UUID, uuid4

import pytest
import time_machine
from docx import Document
from pydantic_ai import models
from pydantic_ai.exceptions import ModelHTTPError
from pydantic_ai.models.test import TestModel
from pypdf import PdfWriter
from pypdf.generic import DecodedStreamObject, DictionaryObject, NameObject
from sqlalchemy import select, update

from campus.core import clock
from campus.core.tasks import WorkerResources
from campus.modules.ai import gateway
from campus.modules.ai.models import AiPolicyRow
from campus.modules.identity import AreaKind, Role, User
from campus.modules.publications import Publication
from campus.modules.reference import documents, indexing
from campus.modules.reference.extraction import (
    UnreadableDocumentError,
    extract,
    fragments,
)
from campus.modules.reference.models import ReferenceFragment
from tests.affiliation_helpers import account_id, confirm_areas
from tests.test_ai_gateway import AI_CONSENT, CROSS_BORDER, consent
from tests.test_complaints import call
from tests.test_disputes import administrator, grant, moderator
from tests.test_forum import FORUM, PANEL, comment, section, topic
from tests.test_identity import Auth
from tests.test_listing_semantic_search import OLD, OfflineEmbeddings, grant_ai
from tests.test_listings import auth, borrower, owner, places, staff
from tests.test_moderation_admin import assert_problem
from tests.test_official_affiliation_lists import Storage
from tests.test_profile import Account, Places

__all__ = ["administrator", "auth", "borrower", "moderator", "owner", "places", "staff"]

DOCS = "/api/v1/admin/reference-documents"
REFERENCE = "/api/v1/campus-reference"
RULE = "Bicycle lockers are open until eight."
QUESTION = {"question": "Bicycle"}


class ReferenceStorage(Storage):
    def write_reference_document(self, key: str, data: bytes, media_type: str) -> None:
        self.objects[key] = (media_type, data)


@pytest.fixture
def storage(auth: Auth, monkeypatch: pytest.MonkeyPatch) -> ReferenceStorage:
    fake = ReferenceStorage()
    auth.app.state.settings = auth.settings.model_copy(
        update={"s3_endpoint_url": "https://objects.example"}
    )
    monkeypatch.setattr(documents, "Storage", lambda _: fake)
    monkeypatch.setattr(indexing, "Storage", lambda _: fake)
    return fake


def resources(auth: Auth) -> WorkerResources:
    sessions = auth.app.state.session_factory
    return WorkerResources(auth.app.state.settings, sessions.kw["bind"], sessions)


async def upload(
    admin: Account,
    storage: ReferenceStorage,
    raw: bytes,
    document_id: str | None = None,
) -> str:
    response = await call(
        admin,
        "POST",
        DOCS,
        {"title": "Rules", "size": len(raw), "document_id": document_id},
    )
    assert response.status_code == 201, response.text
    form = response.json()
    storage.objects[form["fields"]["key"]] = (str(uuid4()), raw)
    upload_id: str = form["upload_id"]
    return f"{DOCS}/uploads/{upload_id}/complete"


async def ask(account: Account, question: str) -> dict[str, Any]:
    response = await call(
        account, "POST", f"{REFERENCE}/questions", {"question": question}
    )
    assert response.status_code == 200, response.text
    return dict(response.json())


async def accept_reply(author: Account, path: str, reply: dict[str, Any]) -> None:
    response = await call(
        author, "PATCH", f"{path}/flags", {"accepted_comment_id": reply["id"]}
    )
    assert response.status_code == 200, response.text


@pytest.mark.parametrize(
    "role", ["student", "employee", "alumni", "headman", "moderator", "administrator"]
)
async def test_document_role_matrix(  # noqa: PLR0913, PLR0917 - role matrix fixtures
    owner: Account,
    staff: Account,
    moderator: Account,
    administrator: Account,
    places: Places,
    storage: ReferenceStorage,
    role: str,
) -> None:
    actor = {
        "student": owner,
        "employee": staff,
        "alumni": owner,
        "headman": owner,
        "moderator": moderator,
        "administrator": administrator,
    }[role]
    if role == "alumni":
        await actor.auth.db.execute(
            update(User)
            .where(User.id == account_id(actor))
            .values(account_type="alumni")
        )
        await actor.auth.db.commit()
    if role == "headman":
        await confirm_areas(actor, AreaKind.DORMITORY)
        await grant(actor, Role.HEADMAN, places)
    path = await upload(administrator, storage, RULE.encode())
    assert (await call(administrator, "POST", path)).status_code == 204
    listing = await call(administrator, "GET", DOCS)
    document_path = f"{DOCS}/{listing.json()['items'][0]['id']}"
    expected = 403 if role != "administrator" else None
    for method, route, body, success in (
        ("GET", DOCS, None, 200),
        ("POST", DOCS, {"title": "Test", "size": 4}, 201),
        ("POST", path, None, 204),
        ("DELETE", document_path, None, 204),
    ):
        response = await call(actor, method, route, body)
        assert response.status_code == (expected or success), response.text
    result = await ask(actor, "Unmatched")
    assert result["mode"] == "no_answer"
    assert (result["draft"] is None) == (role == "alumni")


async def test_document_validation_replacement_and_cleanup(
    administrator: Account, owner: Account, storage: ReferenceStorage
) -> None:
    assert_problem(
        await call(
            administrator, "POST", DOCS, {"title": "Too much", "size": 20 * 1024**2 + 1}
        ),
        413,
        "reference_file_too_large",
    )
    path = await upload(administrator, storage, b"\x89PNG\r\n\x1a\n")
    assert_problem(
        await call(administrator, "POST", path), 415, "reference_invalid_file"
    )
    path = await upload(administrator, storage, RULE.encode())
    key = str(uuid4())
    first, replay = await asyncio.gather(
        call(administrator, "POST", path, key=key),
        call(administrator, "POST", path, key=key),
    )
    assert first.status_code == replay.status_code == 204
    result = await ask(owner, "When are bicycle lockers open?")
    assert result["mode"] == "search"
    source = result["citations"][0]
    assert source["source"] == "official"
    assert source["version"] == 1
    fragment_path = f"{REFERENCE}/fragments/{source['id']}"
    assert (await call(owner, "GET", fragment_path)).json() == source

    listing = await call(administrator, "GET", DOCS)
    document = listing.json()["items"][0]
    path = await upload(
        administrator,
        storage,
        "Выдача пропусков по вторникам.".encode(),
        document["id"],
    )
    assert (await call(administrator, "POST", path)).status_code == 204
    assert (await call(owner, "GET", fragment_path)).status_code == 404
    assert (await ask(owner, "Bicycle"))["mode"] == "no_answer"
    current = (await ask(owner, "пропуска"))["citations"]
    assert len(current) == 1
    assert current[0]["version"] == 2
    assert (
        await call(administrator, "DELETE", f"{DOCS}/{document['id']}")
    ).status_code == 204
    assert (await ask(owner, "пропуска"))["mode"] == "no_answer"
    with time_machine.travel(clock.now() + timedelta(hours=1)):
        await indexing.refresh_reference(resources(owner.auth))
    assert storage.objects == {}


@pytest.mark.parametrize("change", ["unsolve", "hide", "delete", "answer_delete"])
async def test_forum_reference_respects_visibility_and_lifecycle(
    administrator: Account,
    owner: Account,
    borrower: Account,
    places: Places,
    change: str,
) -> None:
    await confirm_areas(owner, AreaKind.DORMITORY)
    area = await call(
        administrator,
        "POST",
        f"{PANEL}/sections",
        {"name": "Dorm", "name_ru": "Общежитие", "dormitory_id": str(places.dubki)},
    )
    assert area.status_code == 201, area.text
    topic_id = await topic(
        owner, area.json()["id"], title="Laundry", body="When can I wash clothes?"
    )
    path = f"{FORUM}/topics/{topic_id}"
    reply = await comment(owner, path, body="The laundromat opens at noon.")
    await comment(owner, path, body="This unselected response mentions aardvarks.")
    await accept_reply(owner, path, reply)
    worker = resources(owner.auth)
    await indexing.refresh_reference(worker)

    result = await ask(owner, "Laundry")
    assert result["mode"] == "search"
    citation = result["citations"][0]
    assert citation["source"] == "community"
    assert citation["topic_id"] == topic_id
    assert citation["text"] == "The laundromat opens at noon."
    official = await call(owner, "GET", f"{REFERENCE}/official-search?q=Laundry")
    assert official.status_code == 200, official.text
    assert official.json()["items"] == []
    fragment = f"{REFERENCE}/fragments/{citation['id']}"
    assert (await ask(borrower, "Laundry"))["mode"] == "no_answer"
    assert (await call(borrower, "GET", fragment)).status_code == 404
    assert (await ask(owner, "aardvarks"))["mode"] == "no_answer"
    if change == "unsolve":
        assert (
            await call(owner, "PATCH", f"{path}/flags", {"solved": False})
        ).status_code == 200
    elif change == "hide":
        await owner.auth.db.execute(
            update(Publication)
            .where(Publication.id == UUID(topic_id))
            .values(status="hidden", hide_source="moderator")
        )
        await owner.auth.db.commit()
    elif change == "delete":
        assert (await call(owner, "DELETE", path)).status_code == 204
    else:
        assert (
            await call(owner, "DELETE", f"{path}/comments/{reply['id']}")
        ).status_code == 204
    assert (await call(owner, "GET", fragment)).status_code == 404
    assert (await ask(owner, "Laundry"))["mode"] == "no_answer"
    await indexing.refresh_reference(worker)
    async with worker.sessions() as session:
        assert await session.scalar(select(ReferenceFragment.id)) is None


async def test_hybrid_grounding_consent_and_quota(  # noqa: PLR0915 - provider lifecycle
    administrator: Account,
    owner: Account,
    borrower: Account,
    storage: ReferenceStorage,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    auth = owner.auth
    auth.app.state.settings = auth.app.state.settings.model_copy(
        update={
            "ai_model": "openai:offline",
            "ai_embedding_model": OLD,
            "ai_embedding_timeout": 2.0,
        }
    )
    embeddings = OfflineEmbeddings()
    monkeypatch.setattr(models, "ALLOW_MODEL_REQUESTS", False)
    monkeypatch.setattr(gateway, "infer_embedding_model", embeddings.model)
    calls: list[str] = []

    def model(_name: str) -> TestModel:
        calls.append(_name)
        return TestModel(
            custom_output_text='{"quotes":[{"source":1,"quote":"open until eight"}]}'
        )

    monkeypatch.setattr(gateway, "infer_model", model)
    await grant_ai(administrator)
    await grant_ai(owner)
    path = await upload(administrator, storage, RULE.encode())
    assert (await call(administrator, "POST", path)).status_code == 204
    assert (await ask(owner, "Unmatched"))["mode"] == "no_answer"
    assert calls == []
    assert embeddings.calls == []
    await indexing.refresh_reference(resources(auth))
    assert embeddings.calls[0][1:] == ("document", RULE)
    result = await ask(owner, "cycling")
    assert result["mode"] == "answer"
    assert result["answer"] == "open until eight"
    assert len(result["citations"]) == len(calls) == 1
    usage = (await call(owner, "GET", "/api/v1/me/ai/usage")).json()
    assert usage["daily_tokens_remaining"] < auth.settings.ai_daily_tokens
    count = len(embeddings.calls)
    assert (await ask(borrower, "Bicycle"))["mode"] == "search"
    assert len(calls) == 1
    assert len(embeddings.calls) == count
    assert (await ask(owner, "Unmatched"))["mode"] == "no_answer"
    assert len(calls) == 1

    await grant_ai(borrower)
    await auth.db.execute(
        update(User)
        .where(User.id == account_id(borrower))
        .values(account_type="alumni")
    )
    await auth.db.commit()
    assert (await ask(borrower, "cycling"))["mode"] == "search"
    assert len(calls) == 1

    await auth.db.execute(update(AiPolicyRow).values(daily_requests=1))
    await auth.db.commit()
    assert (await ask(owner, "Bicycle"))["mode"] == "search"
    assert len(calls) == 1
    await auth.db.execute(update(AiPolicyRow).values(daily_requests=None))
    await auth.db.commit()

    def invalid(_name: str) -> TestModel:
        return TestModel(
            custom_output_text='{"quotes":[{"source":99,"quote":"invented"}]}'
        )

    monkeypatch.setattr(gateway, "infer_model", invalid)
    assert (await ask(owner, "Bicycle"))["mode"] == "search"

    def unavailable(_name: str) -> TestModel:
        raise ModelHTTPError(503, _name)

    monkeypatch.setattr(gateway, "infer_model", unavailable)
    assert (await ask(owner, "Bicycle"))["mode"] == "search"
    await consent(auth, owner.headers, AI_CONSENT, accepted=False)
    await consent(auth, owner.headers, CROSS_BORDER, accepted=False)
    assert (await ask(owner, "cycling"))["mode"] == "no_answer"


@pytest.mark.parametrize("withheld", ["question", "answer"])
@pytest.mark.parametrize("revoke_after_selection", [False, True])
async def test_forum_authors_must_consent_before_transfer(
    owner: Account,
    borrower: Account,
    monkeypatch: pytest.MonkeyPatch,
    withheld: str,
    revoke_after_selection: bool,
) -> None:
    auth = owner.auth
    auth.app.state.settings = auth.settings.model_copy(
        update={"ai_model": "openai:offline", "ai_embedding_model": OLD}
    )
    monkeypatch.setattr(models, "ALLOW_MODEL_REQUESTS", False)
    embeddings = OfflineEmbeddings()
    monkeypatch.setattr(gateway, "infer_embedding_model", embeddings.model)
    await grant_ai(owner)
    author, respondent = (
        (borrower, owner) if withheld == "question" else (owner, borrower)
    )
    path = f"{FORUM}/topics/{await topic(author, await section(author))}"
    reply = await comment(respondent, path, body="Meet at the track.")
    await accept_reply(author, path, reply)
    selected: list[UUID] = []
    if revoke_after_selection:
        await grant_ai(borrower)
        write_vector = indexing._write_vector

        async def revoke_then_write(
            worker: WorkerResources, ids: list[UUID], model: str
        ) -> None:
            selected.extend(ids)
            await consent(auth, borrower.headers, AI_CONSENT, accepted=False)
            await write_vector(worker, ids, model)

        monkeypatch.setattr(indexing, "_write_vector", revoke_then_write)
    await indexing.refresh_reference(resources(auth))
    assert bool(selected) == revoke_after_selection
    assert (await ask(owner, "runners"))["mode"] == "search"
    assert embeddings.calls == []


def test_document_extraction_and_overlapping_fragments() -> None:
    data = BytesIO()
    doc = Document()
    doc.add_paragraph("Правила общежития")
    doc.add_table(rows=1, cols=1).cell(0, 0).text = "Open until eight."
    doc.save(data)
    media_type, text = extract(data.getvalue(), 100, 1_000_000)
    assert "wordprocessingml" in media_type
    assert text == "Правила общежития\nOpen until eight."

    writer = PdfWriter()
    page = writer.add_blank_page(100, 100)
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
    stream.set_data(b"BT /F1 10 Tf (Library hours) Tj ET")
    page[NameObject("/Contents")] = stream
    pdf = BytesIO()
    writer.write(pdf)
    assert extract(pdf.getvalue(), 100, 1_000_000) == (
        "application/pdf",
        "Library hours",
    )
    assert list(fragments("alpha beta gamma delta", 12, 3)) == [
        "alpha beta",
        "eta gamma",
        "mma delta",
    ]
    for invalid in (b"", b"\x00", b"\xff\xfe", b"%PDF-1.4"):
        with pytest.raises(UnreadableDocumentError):
            extract(invalid, 100, 1_000_000)
