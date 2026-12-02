"""Account recovery acceptance tests on PostgreSQL and Redis."""

import asyncio
from typing import Any
from uuid import UUID, uuid4

import httpx2
import pytest
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from sqlalchemy import select, update

from campus.core.audit import AuditRecord
from campus.core.outbox import OutboxMessage
from campus.core.web import ProblemError
from campus.modules.identity import Role, RoleAssignment, User
from campus.modules.reputation import (
    DeviceKey,
    OfflineQrPayload,
    base64url_encode,
    offline_signing_key,
)
from campus.modules.reputation.service import ConfirmationAction
from tests import test_profile
from tests.panel import open_panel
from tests.test_identity import EMAIL, Auth
from tests.test_profile import Account, Places
from tests.test_secondary_emails import add

pytest_plugins = ["tests.test_identity"]
places = test_profile.places

ADMIN_EMAIL = "administrator@staff.example"
NEW_EMAIL = "replacement@university.example"
OTHER_EMAIL = "secondary@staff.example"


async def login(auth: Auth, email: str) -> Account:
    return Account(auth, await auth.login(email=email, device_id=str(uuid4())))


@pytest.fixture
async def administrator(auth: Auth) -> Account:
    actor = await login(auth, ADMIN_EMAIL)
    auth.db.add(
        RoleAssignment(
            user_id=UUID(actor.tokens["user"]["id"]), role=Role.ADMINISTRATOR
        )
    )
    await auth.db.commit()
    await open_panel(auth.db, actor.tokens)
    return actor


async def recover(
    actor: Account,
    user_id: str,
    *,
    data: dict[str, Any] | None = None,
    key: str | None = None,
) -> httpx2.Response:
    return await actor.auth.client.post(
        f"/api/v1/admin/users/{user_id}/login-recovery",
        json=data
        if data is not None
        else {
            "new_email": NEW_EMAIL,
            "replaced_email": EMAIL,
            "document_type": "student_id",
        },
        headers={**actor.headers, "Idempotency-Key": key or str(uuid4())},
    )


def problem(response: httpx2.Response, status: int, code: str) -> None:
    assert response.status_code == status, response.text
    assert response.headers["content-type"] == "application/problem+json"
    assert response.json()["code"] == code


@pytest.mark.parametrize(
    ("account_type", "role"),
    [
        ("student", None),
        ("employee", None),
        ("alumni", None),
        ("former_employee", None),
        ("student", Role.HEADMAN),
        ("student", Role.MODERATOR),
        ("employee", Role.ADMINISTRATOR),
    ],
)
async def test_role_matrix(
    auth: Auth, places: Places, account_type: str, role: Role | None
) -> None:
    target = await login(auth, EMAIL)
    actor = await login(auth, ADMIN_EMAIL)
    actor_id = UUID(actor.tokens["user"]["id"])
    await auth.db.execute(
        update(User).where(User.id == actor_id).values(account_type=account_type)
    )
    if role is not None:
        auth.db.add(
            RoleAssignment(
                user_id=actor_id,
                role=role,
                dormitory_id=places.dubki if role == Role.HEADMAN else None,
            )
        )
    await auth.db.commit()

    if role in {Role.ADMINISTRATOR, Role.MODERATOR}:
        await open_panel(auth.db, actor.tokens)

    response = await recover(actor, target.tokens["user"]["id"])
    if role == Role.ADMINISTRATOR:
        assert response.status_code == 204, response.text
    else:
        problem(response, 403, "forbidden")


async def test_invalid_recovery(auth: Auth, administrator: Account) -> None:
    user = await login(auth, EMAIL)
    target_id = user.tokens["user"]["id"]
    problem(
        await recover(administrator, administrator.tokens["user"]["id"]),
        403,
        "self_login_recovery",
    )
    problem(await recover(administrator, str(uuid4())), 404, "not_found")
    cases: list[tuple[dict[str, str | None], int, str]] = [
        ({"document_type": None}, 422, "validation_failed"),
        ({"document_type": "passport"}, 422, "validation_failed"),
        ({"document_number": "example-number"}, 422, "validation_failed"),
        ({"new_email": "personal@personal.example"}, 422, "email_kind_invalid"),
        ({"new_email": ADMIN_EMAIL}, 409, "email_conflict"),
        ({"replaced_email": ADMIN_EMAIL}, 404, "email_not_found"),
    ]
    for overrides, status, code in cases:
        data: dict[str, str | None] = {
            "new_email": NEW_EMAIL,
            "replaced_email": EMAIL,
            "document_type": "student_id",
            **overrides,
        }
        if data["document_type"] is None:
            del data["document_type"]
        response = await recover(administrator, target_id, data=data)
        problem(response, status, code)
        assert "example-number" not in response.text
    assert (await user.me()).status_code == 200
    assert await auth.db.scalar(select(AuditRecord)) is None


async def register_key(account: Account) -> tuple[str, str]:
    public_key = base64url_encode(
        Ed25519PrivateKey.generate().public_key().public_bytes_raw()
    )
    response = await account.auth.client.put(
        "/api/v1/me/device-key",
        json={"public_key": public_key},
        headers={**account.headers, "Idempotency-Key": str(uuid4())},
    )
    assert response.status_code == 200, response.text
    return response.json()["id"], public_key


async def test_recovery_revokes_credentials_and_notifies_once(
    auth: Auth, administrator: Account
) -> None:
    first_device_id, second_device_id = str(uuid4()), str(uuid4())
    target = Account(auth, await auth.login(email=EMAIL, device_id=first_device_id))
    other_device = Account(
        auth, await auth.login(email=EMAIL, device_id=second_device_id)
    )
    response = await add(auth, target.tokens, OTHER_EMAIL)
    assert response.status_code == 201, response.text
    retired_id, _ = await register_key(target)
    key_id, public_key = await register_key(target)
    other_key_id, _ = await register_key(other_device)
    old_code = await auth.code()
    unbound_code = await auth.code(NEW_EMAIL)
    mail_before = set(await auth.db.scalars(select(OutboxMessage.id)))
    await auth.db.rollback()

    user_id = target.tokens["user"]["id"]
    key = str(uuid4())
    results = await asyncio.gather(
        recover(administrator, user_id, key=key),
        recover(administrator, user_id, key=key),
    )
    assert [result.status_code for result in results] == [204, 204]
    assert (
        sum(result.headers.get("Idempotent-Replayed") == "true" for result in results)
        == 1
    )
    problem(
        await recover(
            administrator,
            user_id,
            key=key,
            data={
                "new_email": NEW_EMAIL,
                "replaced_email": EMAIL,
                "document_type": "pass",
            },
        ),
        422,
        "idempotency_key_reused",
    )

    for device, device_id in (
        (target, first_device_id),
        (other_device, second_device_id),
    ):
        problem(await device.me(), 401, "unauthorized")
        problem(
            await auth.post(
                "/token/refresh",
                {
                    "refresh_token": device.tokens["refresh_token"],
                    "device_id": device_id,
                },
            ),
            401,
            "refresh_token_invalid",
        )
    for address, code in [(EMAIL, old_code), (NEW_EMAIL, unbound_code)]:
        problem(
            await auth.post(
                "/sign-in", {"email": address, "code": code, "device_id": str(uuid4())}
            ),
            401,
            "sign_in_code_expired",
        )

    signed_in = await sign_in_without_registration(auth, NEW_EMAIL)
    assert signed_in["user"]["id"] == user_id
    new_device = Account(auth, signed_in)
    response = await auth.client.put(
        "/api/v1/me/device-key",
        json={"public_key": public_key},
        headers={**new_device.headers, "Idempotency-Key": str(uuid4())},
    )
    problem(response, 409, "device_key_conflict")

    for id_value in (key_id, other_key_id, retired_id):
        device_key = await auth.db.get(DeviceKey, UUID(id_value))
        assert device_key is not None
        assert device_key.revoked_at is not None
        assert device_key.invalidated_by_recovery
        payload = OfflineQrPayload(
            v=2,
            confirmation_id=uuid4(),
            action=ConfirmationAction.COMPLETE,
            listing_id=uuid4(),
            interaction_id=uuid4(),
            presenter_id=UUID(user_id),
            key_id=device_key.id,
            issued_at=device_key.created_at,
            nonce=uuid4(),
        )
        with pytest.raises(ProblemError, match="qr_key_invalid"):
            await offline_signing_key(auth.db, payload)
    assert await auth.db.scalar(select(User.id).where(User.email == EMAIL)) is None
    audits = (await auth.db.scalars(select(AuditRecord))).all()
    assert len(audits) == 1
    audit = audits[0]
    assert str(audit.actor_id) == administrator.tokens["user"]["id"]
    assert str(audit.object_id) == user_id
    assert audit.action == "identity.login_recovered"
    assert audit.occurred_at is not None
    assert audit.details == {"document_type": "student_id"}
    outbox = (
        await auth.db.scalars(
            select(OutboxMessage).where(OutboxMessage.id.not_in(mail_before))
        )
    ).all()
    notices = [
        message.payload["to"]
        for message in outbox
        if message.topic == "core.mail.send" and "изменены" in message.payload["text"]
    ]
    assert sorted(notices) == sorted([EMAIL, OTHER_EMAIL])
    revoked = [m for m in outbox if m.topic == "identity.sessions_revoked"]
    assert len(revoked) == 1
    assert len(revoked[0].payload["session_ids"]) == 2


async def sign_in_without_registration(auth: Auth, email: str) -> dict[str, Any]:
    response = await auth.post(
        "/sign-in",
        {"email": email, "code": await auth.code(email), "device_id": str(uuid4())},
    )
    assert response.status_code == 200, response.text
    output: dict[str, Any] = response.json()
    return output


async def test_concurrent_sign_in_cannot_survive_recovery(
    auth: Auth, administrator: Account
) -> None:
    target = await login(auth, EMAIL)
    code = await auth.code()
    recovered, signed_in = await asyncio.gather(
        recover(administrator, target.tokens["user"]["id"]),
        auth.post(
            "/sign-in", {"email": EMAIL, "code": code, "device_id": str(uuid4())}
        ),
    )
    assert recovered.status_code == 204, recovered.text
    if signed_in.status_code == 200:
        # Sign-in acquired the account lock first. Its session was revoked.
        problem(await Account(auth, signed_in.json()).me(), 401, "unauthorized")
    else:
        problem(signed_in, 401, "sign_in_code_expired")


async def test_recovery_rejects_replaying_prior_credentials(
    auth: Auth, administrator: Account
) -> None:
    target = await login(auth, EMAIL)
    device_id = str(uuid4())
    sign_in = {"email": EMAIL, "code": await auth.code(), "device_id": device_id}
    sign_in_key = {"Idempotency-Key": str(uuid4())}
    signed_in = await auth.post("/sign-in", sign_in, **sign_in_key)
    assert signed_in.status_code == 200, signed_in.text
    refresh = {
        "refresh_token": signed_in.json()["refresh_token"],
        "device_id": device_id,
    }
    refresh_key = {"Idempotency-Key": str(uuid4())}
    refreshed = await auth.post("/token/refresh", refresh, **refresh_key)
    assert refreshed.status_code == 200, refreshed.text

    recovered = await recover(administrator, target.tokens["user"]["id"])
    assert recovered.status_code == 204, recovered.text
    problem(await auth.post("/sign-in", sign_in, **sign_in_key), 401, "unauthorized")
    problem(
        await auth.post("/token/refresh", refresh, **refresh_key), 401, "unauthorized"
    )


@pytest.mark.parametrize("account_type", ["alumni", "former_employee"])
async def test_restricted_account_replaces_backup(
    auth: Auth, administrator: Account, account_type: str
) -> None:
    account = await login(auth, EMAIL)
    old_backup = "old@personal.example"
    added = await add(auth, account.tokens, old_backup, "backup")
    assert added.status_code == 201, added.text
    user_id = account.tokens["user"]["id"]
    await auth.db.execute(
        update(User).where(User.id == UUID(user_id)).values(account_type=account_type)
    )
    await auth.db.commit()

    problem(await recover(administrator, user_id), 422, "email_kind_invalid")
    new = "new@personal.example"
    response = await recover(
        administrator,
        user_id,
        data={"new_email": new, "replaced_email": EMAIL, "document_type": "pass"},
    )
    assert response.status_code == 204, response.text
    current = await sign_in_without_registration(auth, new)
    assert current["user"]["id"] == user_id
    assert current["user"]["account_type"] == account_type
    emails = await auth.client.get(
        "/api/v1/me/emails", headers=Account(auth, current).headers
    )
    assert [(email["email"], email["kind"]) for email in emails.json()] == [
        (new, "backup")
    ]


async def test_parallel_address_claim_has_one_winner(
    auth: Auth, administrator: Account
) -> None:
    first = await login(auth, EMAIL)
    second = await login(auth, OTHER_EMAIL)
    responses = await asyncio.gather(
        recover(administrator, first.tokens["user"]["id"]),
        recover(
            administrator,
            second.tokens["user"]["id"],
            data={
                "new_email": NEW_EMAIL,
                "replaced_email": OTHER_EMAIL,
                "document_type": "student_id",
            },
        ),
    )
    assert sorted(response.status_code for response in responses) == [204, 409]
    records = (await auth.db.scalars(select(AuditRecord))).all()
    assert len(records) == 1
