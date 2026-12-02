"""Official-list rights, background processing and address races on PostgreSQL."""

import asyncio
from dataclasses import dataclass, field
from datetime import timedelta
from typing import Any
from uuid import UUID, uuid4

import httpx2
import pytest
import time_machine
from botocore.exceptions import ClientError
from pydantic import SecretStr
from sqlalchemy import select, update

from campus.core import clock
from campus.core.audit import AuditRecord
from campus.core.config import encryption_key
from campus.core.deadlines import process_due_deadlines
from campus.core.outbox import process_outbox
from campus.modules.identity import AreaKind, Role, Session, User, official_lists
from campus.modules.identity.official_lists import OfficialListEntry, address_hash
from campus.modules.profiles import official_list_api
from tests.affiliation_helpers import account_id
from tests.panel import open_panel, session_id
from tests.test_affiliation_verification import assign, grant_headman, problem
from tests.test_identity import EMAIL, Auth
from tests.test_profile import Account, Places, auth, moscow_profile, places
from tests.test_secondary_emails import add
from tests.web_app import ENCRYPTION_KEY

__all__ = ["auth", "places"]

PATH = "/api/v1/admin/official-affiliation-lists"
FRESH = "fresh@university.example"
LINKED = "linked@university.example"
MISSING = "missing@university.example"


def object_error(status: int) -> ClientError:
    return ClientError(
        {
            "ResponseMetadata": {
                "HTTPStatusCode": status,
                "HostId": "",
                "RequestId": "",
                "HTTPHeaders": {},
                "RetryAttempts": 0,
            }
        },
        "S3",
    )


@dataclass
class Storage:
    objects: dict[str, tuple[str, bytes]] = field(default_factory=dict)
    max_bytes: int = 0

    def upload_form(self, key: str, max_bytes: int, ttl: timedelta) -> dict[str, Any]:
        assert ttl.total_seconds() > 0
        self.max_bytes = max_bytes
        return {"url": "https://storage.example", "fields": {"key": key}}

    def object_metadata(self, key: str) -> tuple[int, str]:
        if key not in self.objects:
            raise object_error(404)
        etag, data = self.objects[key]
        return len(data), etag

    def read_version(self, key: str, etag: str, max_bytes: int) -> bytes:
        if key not in self.objects:
            raise object_error(404)
        current, data = self.objects[key]
        if current != etag:
            raise object_error(412)
        return data[: max_bytes + 1]

    def delete(self, key: str) -> None:
        self.objects.pop(key, None)


@pytest.fixture
def storage(auth: Auth, monkeypatch: pytest.MonkeyPatch) -> Storage:
    fake = Storage()
    settings = auth.settings.model_copy(
        update={"affiliation_list_secret": SecretStr(ENCRYPTION_KEY)}
    )
    auth.settings = auth.app.state.settings = settings
    monkeypatch.setattr(official_list_api, "Storage", lambda _: fake)
    monkeypatch.setattr(official_lists, "Storage", lambda _: fake)
    monkeypatch.setattr(official_lists, "get_settings", lambda: auth.app.state.settings)
    return fake


@pytest.fixture
async def admin(auth: Auth, storage: Storage) -> Account:
    assert not storage.objects
    account = Account(auth, await auth.login(email="admin@university.example"))
    await assign(account, Role.ADMINISTRATOR)
    await open_panel(auth.db, account.tokens)
    return account


async def call(
    actor: Account,
    method: str,
    path: str = PATH,
    data: dict[str, Any] | None = None,
    *,
    key: str | None = None,
) -> httpx2.Response:
    return await actor.auth.client.request(
        method,
        path,
        json=data,
        headers={**actor.headers, "Idempotency-Key": key or str(uuid4())},
    )


def input_for(
    area: UUID, *, kind: str = "dormitory", size: int = 128
) -> dict[str, Any]:
    return {"area_id": str(area), "kind": kind, "size": size}


def roster(area: UUID, *emails: str) -> bytes:
    return (
        "email,area_id\n" + "".join(f"{email},{area}\n" for email in emails)
    ).encode()


async def begin(
    admin: Account, storage: Storage, area: UUID, raw: bytes, *, kind: str = "dormitory"
) -> str:
    response = await call(admin, "POST", data=input_for(area, kind=kind, size=len(raw)))
    assert response.status_code == 201, response.text
    form = response.json()
    storage.objects[form["fields"]["key"]] = (str(uuid4()), raw)
    upload_id: str = form["id"]
    return upload_id


async def submit(admin: Account, upload_id: str) -> httpx2.Response:
    response = await call(admin, "POST", f"{PATH}/{upload_id}/complete")
    assert response.status_code == 202, response.text
    return response


async def process(auth: Auth) -> None:
    sessions = auth.app.state.session_factory
    settings = auth.settings
    while await process_outbox(sessions, settings):
        pass


async def report(admin: Account, upload_id: str) -> dict[str, Any]:
    response = await call(admin, "GET", f"{PATH}/{upload_id}")
    assert response.status_code == 200, response.text
    result: dict[str, Any] = response.json()
    return result


async def test_hashes_replacement_registration_and_linking(
    admin: Account, storage: Storage, places: Places
) -> None:
    auth = admin.auth
    owner = Account(auth, await auth.login())
    assert (
        await owner.put(moscow_profile(places, dormitory_id=None))
    ).status_code == 200
    foreign = Account(auth, await auth.login(email="other@university.example"))
    assert (
        await foreign.put(
            moscow_profile(
                places,
                city_id=str(places.perm),
                faculty_id=str(places.perm_faculty),
                dormitory_id=None,
            )
        )
    ).status_code == 200
    raw = roster(
        places.dubki, EMAIL.upper(), FRESH, LINKED, MISSING, "other@university.example"
    )
    raw += f'invalid,{places.dubki}\n{EMAIL},{places.dubki}\n"unterminated\n'.encode()
    upload_id = await begin(admin, storage, places.dubki, raw)
    assert (await submit(admin, upload_id)).json()["status"] == "processing"
    await process(auth)
    assert await report(admin, upload_id) == {
        "id": upload_id,
        "kind": "dormitory",
        "area_id": str(places.dubki),
        "status": "completed",
        "failure": None,
        "matched": 2,
        "confirmed": 1,
        "not_found": 3,
        "error_count": 3,
        "errors": [
            {"row": 7, "code": "invalid_address"},
            {"row": 8, "code": "duplicate"},
            {"row": 9, "code": "invalid_row"},
        ],
    }
    assert not storage.objects
    assert storage.max_bytes == auth.settings.affiliation_list_max_bytes
    assert (await owner.me()).json()["dormitory_affiliation"] == "confirmed"
    assert (await foreign.me()).json()["dormitory_id"] is None

    fresh = (await auth.login(email=FRESH))["user"]
    assert fresh["city_id"] == str(places.moscow)
    assert fresh["dormitory_id"] == str(places.dubki)
    assert fresh["dormitory_affiliation"] == "confirmed"
    assert fresh["faculty_id"] is None
    assert not fresh["profile_complete"]
    assert (await add(auth, owner.tokens, LINKED)).status_code == 201

    linked_faculty = "faculty@university.example"
    faculty_id = await begin(
        admin,
        storage,
        places.economics,
        roster(places.economics, linked_faculty),
        kind="faculty",
    )
    await submit(admin, faculty_id)
    await process(auth)
    assert (await add(auth, owner.tokens, linked_faculty)).status_code == 201
    assert (await owner.me()).json()["faculty_affiliation"] == "confirmed"

    replacement_id = await begin(admin, storage, places.dubki, roster(places.dubki))
    await submit(admin, replacement_id)
    await process(auth)
    missing = (await auth.login(email=MISSING))["user"]
    assert missing["dormitory_id"] is None
    assert (await owner.me()).json()["dormitory_affiliation"] == "confirmed"

    secret = auth.settings.affiliation_list_secret
    assert secret is not None
    assert list(await auth.db.scalars(select(OfficialListEntry.address_hash))) == [
        address_hash(encryption_key(secret), linked_faculty)
    ]
    uploads = list(
        await auth.db.scalars(
            select(AuditRecord).where(
                AuditRecord.action == "identity.official_list.uploaded"
            )
        )
    )
    assert len(uploads) == 3
    assert {entry.actor_id for entry in uploads} == {account_id(admin)}
    assert all(EMAIL not in str(entry.details) for entry in uploads)
    await auth.db.rollback()


@pytest.mark.usefixtures("storage")
@pytest.mark.parametrize(
    "role",
    [
        "student",
        "employee",
        "alumni",
        "former_employee",
        "headman",
        "moderator",
        "administrator",
    ],
)
async def test_panel_role_matrix(auth: Auth, places: Places, role: str) -> None:
    actor = Account(
        auth,
        await auth.login(
            email="teacher@staff.example"
            if role in {"employee", "former_employee"}
            else EMAIL
        ),
    )
    if role == "headman":
        assert (await actor.put(moscow_profile(places))).status_code == 200
        await grant_headman(actor, places, AreaKind.DORMITORY)
    elif role in {"moderator", "administrator"}:
        await assign(actor, Role(role))
    elif role in {"alumni", "former_employee"}:
        await auth.db.execute(
            update(User).where(User.id == account_id(actor)).values(account_type=role)
        )
        await auth.db.commit()
    await open_panel(auth.db, actor.tokens)
    start = await call(actor, "POST", data=input_for(places.dubki))
    allowed = role == "administrator"
    assert start.status_code == (201 if allowed else 403), start.text
    upload_id = start.json()["id"] if allowed else str(uuid4())
    checks = [
        (await call(actor, "GET", f"{PATH}/{upload_id}"), 200),
        (await call(actor, "POST", f"{PATH}/{upload_id}/complete"), 409),
        (
            await call(
                actor,
                "GET",
                f"/api/v1/admin/users/{account_id(actor)}/affiliations/card",
            ),
            200,
        ),
    ]
    for response, success in checks:
        if not allowed:
            problem(response, 403, "forbidden")
        else:
            assert response.status_code == success, response.text


async def test_totp_idempotency_size_and_invalid_content(
    admin: Account, storage: Storage, places: Places
) -> None:
    auth = admin.auth
    settings = auth.settings
    db = auth.db
    data = input_for(places.dubki)
    await db.execute(
        update(Session)
        .where(Session.id == session_id(admin.tokens))
        .values(second_factor_at=None)
    )
    await db.commit()
    problem(await call(admin, "POST", data=data), 403, "second_factor_required")
    await open_panel(db, admin.tokens)
    problem(
        await call(
            admin,
            "POST",
            data=input_for(places.dubki, size=settings.affiliation_list_max_bytes + 1),
        ),
        413,
        "official_list_too_large",
    )
    key = str(uuid4())
    first = await call(admin, "POST", data=data, key=key)
    assert first.status_code == 201, first.text
    identical = await call(admin, "POST", data=data, key=key)
    assert identical.json() == first.json()
    assert identical.headers["idempotent-replayed"] == "true"
    problem(
        await call(admin, "POST", data=input_for(places.dubki, size=99), key=key),
        422,
        "idempotency_key_reused",
    )
    form = first.json()
    storage.objects[form["fields"]["key"]] = (
        "too-large",
        bytes(settings.affiliation_list_max_bytes + 1),
    )
    problem(
        await call(admin, "POST", f"{PATH}/{form['id']}/complete"),
        413,
        "official_list_too_large",
    )

    good = await begin(admin, storage, places.dubki, roster(places.dubki, FRESH))
    await submit(admin, good)
    await process(auth)
    for raw in (
        b"\xff\x00",
        b"unrecognized,columns\n",
        roster(places.dubki, "not-a-mailbox"),
    ):
        bad = await begin(admin, storage, places.dubki, raw)
        await submit(admin, bad)
        await process(auth)
        assert (await report(admin, bad))["failure"] == "invalid_csv"
    assert (await auth.login(email=FRESH))["user"][
        "dormitory_affiliation"
    ] == "confirmed"

    with time_machine.travel(
        clock.now() + settings.affiliation_list_upload_ttl, tick=False
    ):
        await process_due_deadlines(auth.app.state.session_factory, settings)
        assert not storage.objects
        problem(
            await call(admin, "POST", f"{PATH}/{form['id']}/complete"),
            409,
            "official_list_upload_expired",
        )


async def test_parallel_lists_and_registration(
    admin: Account, storage: Storage, places: Places
) -> None:
    auth = admin.auth
    first = await begin(admin, storage, places.dubki, roster(places.dubki, FRESH))
    second = await begin(
        admin, storage, places.dubki, roster(places.dubki, FRESH, MISSING)
    )
    await submit(admin, first)
    await submit(admin, second)
    await asyncio.gather(process(auth), process(auth), auth.login(email=MISSING))
    assert (await report(admin, second))["status"] == "completed"
    assert (await report(admin, first))["status"] in {"completed", "superseded"}
    entries = list(await auth.db.scalars(select(OfficialListEntry.upload_id)))
    assert entries == [UUID(second), UUID(second)]
    await auth.db.rollback()
    tokens = await auth.login(email=MISSING)
    assert tokens["user"]["dormitory_affiliation"] == "confirmed"
