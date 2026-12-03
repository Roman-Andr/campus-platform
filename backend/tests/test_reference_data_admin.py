"""Administrator reference data on PostgreSQL, including write races."""

import asyncio
from typing import Any
from uuid import UUID, uuid4

import pytest
import time_machine
from sqlalchemy import select

from campus.core import clock
from campus.core.audit import AuditRecord
from campus.core.outbox import OutboxMessage
from campus.modules.identity import Role, User
from campus.modules.listings import Listing
from tests.test_identity import EMAIL, Auth
from tests.test_moderation_admin import assert_problem, call, sign_in
from tests.test_profile import Account, Places, auth, moscow_profile, places

__all__ = ["auth", "places"]

ROOT = "/admin/reference-data"
CITY = {
    "kind": "cities",
    "code": "minsk",
    "name_ru": "Минск",
    "name_en": "Minsk",
    "timezone": "Europe/Minsk",
}
DOMAIN_HOST = "campus.example"
DOMAIN = {
    "kind": "email-domains",
    "domain": DOMAIN_HOST,
    "account_type": "employee",
    "active": True,
}
LABEL = {"code": "guitar", "name_ru": "Гитара", "name_en": "Guitar"}
PLACE = {"code": "central", "name_ru": "Центральный", "name_en": "Central"}


@pytest.fixture
async def admin(auth: Auth) -> Account:
    return await sign_in(auth, "administrator@staff.example", role=Role.ADMINISTRATOR)


async def create_entry(admin: Account, data: dict[str, Any]) -> dict[str, Any]:
    response = await call(admin, "POST", f"{ROOT}/{data['kind']}", data)
    assert response.status_code == 201, response.text
    entry: dict[str, Any] = response.json()
    return entry


@pytest.mark.parametrize(
    ("role", "account_type", "expected"),
    [
        (Role.ADMINISTRATOR, "employee", [200, 200, 201, 200, 204]),
        (Role.MODERATOR, "employee", [403] * 5),
        (Role.HEADMAN, "student", [403] * 5),
        (None, "student", [403] * 5),
        (None, "employee", [403] * 5),
        (None, "alumni", [403] * 5),
        (None, "former_employee", [403] * 5),
        (None, None, [401] * 5),
    ],
)
async def test_reference_role_matrix(
    auth: Auth,
    places: Places,
    role: Role | None,
    account_type: str | None,
    expected: list[int],
) -> None:
    account = (
        await sign_in(auth, EMAIL, role=role, account_type=account_type, places=places)
        if account_type is not None
        else Account(auth, {"access_token": "invalid"})
    )
    path = f"{ROOT}/cities"
    item = f"{path}/{places.perm}"
    updated = {**CITY, "code": "perm", "name_en": "Perm Campus"}
    probes = [
        ("GET", path, None),
        ("GET", item, None),
        ("POST", path, CITY),
        ("PUT", f"{item}?version=1", updated),
        ("DELETE", f"{path}/{uuid4()}?version=1", None),
    ]
    for index, (method, url, data) in enumerate(probes):
        request_url = url
        if method == "DELETE" and role == Role.ADMINISTRATOR:
            entry = await create_entry(account, {**CITY, "code": "temporary"})
            request_url = f"{path}/{entry['id']}?version=1"
        response = await call(account, method, request_url, data)
        assert response.status_code == expected[index], response.text


@pytest.mark.parametrize(
    "kind", ["dormitories", "faculties", "categories", "skill-tags"]
)
async def test_localized_entries(admin: Account, places: Places, kind: str) -> None:
    fields = (
        {**PLACE, "city_id": str(places.moscow)}
        if kind in ("dormitories", "faculties")
        else LABEL
    )
    data = {**fields, "kind": kind}
    entry = await create_entry(admin, data)
    path = f"{ROOT}/{kind}/{entry['id']}"
    assert entry == {**data, "id": entry["id"], "version": 1}
    assert (await call(admin, "GET", path)).json() == entry
    assert_problem(
        await call(admin, "POST", f"{ROOT}/{kind}", data), 409, "reference_duplicate"
    )
    updated = await call(admin, "PUT", f"{path}?version=1", {**data, "name_en": "New"})
    assert updated.status_code == 200, updated.text
    assert updated.json() == {**entry, "name_en": "New", "version": 2}
    assert (await call(admin, "DELETE", f"{path}?version=2")).status_code == 204
    assert_problem(await call(admin, "GET", path), 404, "not_found")


@pytest.mark.parametrize(
    ("kind", "data", "code"),
    [
        ("cities", {**CITY, "timezone": "GMT+3"}, "validation_failed"),
        ("cities", {**CITY, "name_ru": "  "}, "validation_failed"),
        ("cities", {**CITY, "name_en": ""}, "validation_failed"),
        ("cities", {**CITY, "name_en": "A\0B"}, "validation_failed"),
        ("cities", {**CITY, "code": "bad code"}, "validation_failed"),
        ("cities", {**LABEL, "kind": "skill-tags"}, "reference_kind_mismatch"),
        (
            "email-domains",
            {**DOMAIN, "account_type": "administrator"},
            "validation_failed",
        ),
        ("email-domains", {**DOMAIN, "domain": "not a domain"}, "validation_failed"),
        *[
            (
                kind,
                {**PLACE, "kind": kind, "city_id": str(uuid4())},
                "reference_city_unknown",
            )
            for kind in ("dormitories", "faculties")
        ],
    ],
)
async def test_invalid_reference_data(
    admin: Account, kind: str, data: dict[str, Any], code: str
) -> None:
    assert_problem(await call(admin, "POST", f"{ROOT}/{kind}", data), 422, code)


async def test_linked_reference_data_cannot_be_deleted_or_moved(
    auth: Auth, admin: Account, places: Places
) -> None:
    student = Account(auth, await auth.login())
    profile = await student.put(moscow_profile(places))
    assert profile.status_code == 200, profile.text
    tag = await create_entry(admin, {**LABEL, "kind": "skill-tags"})
    skills = await call(student, "PUT", "/me/skills", {"can": [tag["id"]], "wants": []})
    assert skills.status_code == 200, skills.text
    category = await create_entry(admin, {**LABEL, "kind": "categories"})
    listing = Listing(
        author_id=UUID(student.tokens["user"]["id"]),
        city_id=places.moscow,
        category_id=UUID(category["id"]),
        kind="giveaway",
        title="Archived item",
        description="",
        visibility="city",
        status="completed",
    )
    auth.db.add(listing)
    await auth.db.commit()
    for kind, entry_id in [
        ("categories", category["id"]),
        ("cities", places.moscow),
        ("dormitories", places.dubki),
        ("faculties", places.economics),
        ("skill-tags", tag["id"]),
    ]:
        path = f"{ROOT}/{kind}/{entry_id}"
        assert_problem(
            await call(admin, "DELETE", f"{path}?version=1"), 409, "reference_in_use"
        )
        if kind in ("dormitories", "faculties"):
            body = (await call(admin, "GET", path)).json()
            del body["id"]
            del body["version"]
            response = await call(
                admin, "PUT", f"{path}?version=1", {**body, "city_id": str(places.perm)}
            )
            assert_problem(response, 409, "reference_city_fixed")
    assert (await student.me()).json()["city_id"] == str(places.moscow)
    assert (await call(student, "GET", "/me/skills")).json() == skills.json()


async def test_audited_races_replay_and_localized_public_read(admin: Account) -> None:
    auth = admin.auth
    other = await sign_in(auth, "other@staff.example", role=Role.ADMINISTRATOR)
    key = str(uuid4())
    path = f"{ROOT}/cities"
    with time_machine.travel(clock.now(), tick=False) as frozen:
        created, replayed = await asyncio.gather(
            call(admin, "POST", path, CITY, key=key),
            call(admin, "POST", path, CITY, key=key),
        )
        assert created.status_code == replayed.status_code == 201
        assert created.json() == replayed.json()
        assert "true" in [
            response.headers.get("Idempotent-Replayed")
            for response in (created, replayed)
        ]
        assert_problem(
            await call(admin, "POST", path, {**CITY, "name_en": "Changed"}, key=key),
            422,
            "idempotency_key_reused",
        )
        old = created.json()
        item = f"{path}/{old['id']}"
        frozen.shift(1)
        edits = await asyncio.gather(
            call(
                admin, "PUT", f"{item}?version=1", {**CITY, "name_en": "Minsk Campus"}
            ),
            call(other, "PUT", f"{item}?version=1", {**CITY, "name_en": "Minsk City"}),
        )
        accepted, stale = sorted(edits, key=lambda response: response.status_code)
        assert accepted.status_code == 200, accepted.text
        assert_problem(stale, 409, "reference_stale")
        new = accepted.json()
        assert new["version"] == stale.json()["current_version"] == 2
        assert_problem(
            await call(admin, "DELETE", f"{item}?version=1"), 409, "reference_stale"
        )
        records = (
            await auth.db.scalars(
                select(AuditRecord)
                .where(AuditRecord.object_id == UUID(old["id"]))
                .order_by(AuditRecord.occurred_at)
            )
        ).all()
        assert [record.action for record in records] == [
            "reference_data.create",
            "reference_data.update",
        ]
        winner = admin if new["name_en"] == "Minsk Campus" else other
        assert [str(record.actor_id) for record in records] == [
            admin.tokens["user"]["id"],
            winner.tokens["user"]["id"],
        ]
        assert records[1].occurred_at == clock.now()
        assert records[1].before == {"version": 1, "name_en": CITY["name_en"]}
        assert records[1].after == {"version": 2, "name_en": new["name_en"]}
    for locale in ("ru", "en"):
        response = await auth.client.get(
            "/api/v1/university/cities", headers={"Accept-Language": locale}
        )
        assert response.headers["Content-Language"] == locale
        assert response.json()["items"] == [
            {
                "id": new["id"],
                "code": new["code"],
                "name": new[f"name_{locale}"],
                "timezone": CITY["timezone"],
            }
        ]


async def test_domain_retirement_and_reactivation(admin: Account) -> None:
    auth = admin.auth
    domain = await create_entry(admin, {**DOMAIN, "domain": DOMAIN_HOST.upper()})
    assert domain["domain"] == DOMAIN["domain"]
    email = f"existing@{domain['domain']}"
    account = await auth.login(email=email)
    assert account["user"]["account_type"] == "employee"

    path = f"{ROOT}/email-domains/{domain['id']}"
    assert_problem(
        await call(admin, "POST", f"{ROOT}/email-domains", DOMAIN),
        409,
        "reference_duplicate",
    )
    assert_problem(
        await call(
            admin, "PUT", f"{path}?version=1", {**DOMAIN, "account_type": "student"}
        ),
        409,
        "reference_domain_fixed",
    )
    pending_email = f"new@{domain['domain']}"
    pending_code = await auth.code(pending_email)

    key = str(uuid4())
    assert (
        await call(admin, "DELETE", f"{path}?version=1", key=key)
    ).status_code == 204
    replay = await call(admin, "DELETE", f"{path}?version=1", key=key)
    assert replay.status_code == 204
    assert replay.headers["Idempotent-Replayed"] == "true"
    assert (await call(admin, "GET", path)).json() == {
        **domain,
        "active": False,
        "version": 2,
    }
    assert (await call(admin, "DELETE", f"{path}?version=2")).status_code == 204

    public_path = "/api/v1/university/email-domains"
    public = (await auth.client.get(public_path)).json()["items"]
    assert all(row["domain"] != domain["domain"] for row in public)
    response = await auth.post(
        "/sign-in",
        {"email": pending_email, "code": pending_code, "device_id": str(uuid4())},
    )
    assert_problem(response, 401, "sign_in_code_expired")

    await auth.db.rollback()
    before = (await auth.db.scalars(select(OutboxMessage.id))).all()
    reply = await auth.post("/sign-in-codes", {"email": pending_email})
    assert reply.status_code == 202
    assert (await auth.db.scalars(select(OutboxMessage.id))).all() == before
    await auth.db.rollback()

    linked = await auth.login(email=email, device_id=str(uuid4()))
    assert linked["user"]["id"] == account["user"]["id"]
    user = await auth.db.get(User, UUID(linked["user"]["id"]))
    assert user is not None
    assert user.account_type == "employee"
    restored = await call(admin, "PUT", f"{path}?version=2", DOMAIN)
    assert restored.json() == {**domain, "version": 3}
    public = (await auth.client.get(public_path)).json()["items"]
    assert {"domain": DOMAIN["domain"], "account_type": "employee"} in public
