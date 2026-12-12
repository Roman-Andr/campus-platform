"""Public profile page and its privacy settings on PostgreSQL.

Covers the fields of the page, the account type label, the limited profile
of graduates and former employees, who sees the dormitory, faculty and
course under each setting, and that only the owner changes the settings.
"""

from typing import Any
from uuid import UUID, uuid4

import httpx2
import pytest
from sqlalchemy import update

from campus.modules.identity import Role, RoleAssignment, User
from campus.modules.listings import InteractionStatus
from tests.test_identity import Auth
from tests.test_profile import (
    STAFF_EMAIL,
    Account,
    Places,
    auth,
    moscow_profile,
    places,
)
from tests.test_profile_aggregates import seed_interaction

__all__ = ["auth", "places"]

USERS = "/api/v1/users"
DETAILS = ("city", "faculty", "dormitory", "course")


def user_id(account: Account) -> UUID:
    return UUID(account.tokens["user"]["id"])


async def new_account(
    auth: Auth,
    email: str,
    places: Places | None = None,
    account_type: str | None = None,
) -> Account:
    account = Account(auth, await auth.login(email=email))
    if places is not None:
        profile = moscow_profile(places)
        if email.endswith(STAFF_EMAIL.split("@")[1]):
            profile["course"] = None
        assert (await account.put(profile)).status_code == 200
    if account_type is not None:
        await auth.db.execute(
            update(User)
            .where(User.id == user_id(account))
            .values(account_type=account_type)
        )
        await auth.db.commit()
    return account


async def view(reader: Account, owner: Account, locale: str = "en") -> httpx2.Response:
    return await reader.auth.client.get(
        f"{USERS}/{user_id(owner)}",
        headers={"Accept-Language": locale, **reader.headers},
    )


async def set_privacy(
    account: Account, policy: str, target: Account | None = None
) -> httpx2.Response:
    return await account.auth.client.put(
        f"{USERS}/{user_id(target or account)}/privacy",
        json={"details_policy": policy},
        headers={"Idempotency-Key": str(uuid4()), **account.headers},
    )


async def accepted_between(
    author: Account, participant: Account, places: Places, *, accepted: bool = True
) -> None:
    await seed_interaction(
        author,
        author_id=user_id(author),
        participant_id=user_id(participant),
        city_id=places.moscow,
        status=(
            InteractionStatus.ACCEPTED.value
            if accepted
            else InteractionStatus.PENDING.value
        ),
        accepted=accepted,
    )
    await author.auth.db.commit()


def shows_details(response: httpx2.Response) -> bool:
    assert response.status_code == 200, response.text
    body: dict[str, Any] = response.json()
    if body["details"] is None:
        assert body["details_hidden"] is True
        return False
    assert body["details_hidden"] is False
    return True


@pytest.fixture
async def owner(auth: Auth, places: Places) -> Account:
    return await new_account(auth, "owner@university.example", places)


@pytest.fixture
async def readers(auth: Auth, places: Places) -> dict[str, Account]:
    return {
        "student": await new_account(auth, "reader@university.example", places),
        "employee": await new_account(auth, STAFF_EMAIL, places),
        "alumni": await new_account(
            auth, "graduate@university.example", places, "alumni"
        ),
        "former_employee": await new_account(
            auth, "former@staff.example", places, "former_employee"
        ),
    }


async def test_page_has_module_fields_and_no_email(
    owner: Account, readers: dict[str, Account], places: Places
) -> None:
    response = await view(readers["student"], owner)

    assert response.status_code == 200, response.text
    assert response.headers["Cache-Control"] == "private, no-store"
    assert response.headers["Content-Language"] == "en"
    body = response.json()
    assert body["id"] == str(user_id(owner))
    assert (body["first_name"], body["last_name"]) == ("Иван", "O'Neil")
    assert body["account_type"] == "student"
    assert body["limited"] is False
    assert body["photo"] is None
    assert body["skills"] == {"can": [], "wants": []}
    reputation = body["reputation"]
    for counter in (
        "completed_interactions",
        "no_shows",
        "cancelled_after_acceptance",
        "late_cancellations",
    ):
        assert reputation[counter] == 0
    assert reputation["tags"] == []
    assert reputation["rating_state"] == "few_reviews"
    assert body["details"] == {
        "city": {"id": str(places.moscow), "name": "Moscow"},
        "faculty": {"id": str(places.economics), "name": "Economics"},
        "dormitory": {"id": str(places.dubki), "name": "Dubki"},
        "course": 2,
    }
    assert "email" not in response.text
    assert "university.example" not in response.text
    # Names of places follow the request language.
    russian = (await view(readers["student"], owner, "ru")).json()
    assert russian["details"]["faculty"]["name"] == "Экономика"


async def test_public_profile_without_dormitory(owner: Account, places: Places) -> None:
    assert (
        await owner.put(moscow_profile(places, dormitory_id=None))
    ).status_code == 200
    response = await view(owner, owner, "ru")
    assert response.status_code == 200, response.text
    body = response.json()
    assert body["details_hidden"] is False
    assert body["details"] == {
        "city": {"id": str(places.moscow), "name": "Москва"},
        "faculty": {"id": str(places.economics), "name": "Экономика"},
        "dormitory": None,
        "course": 2,
    }
    assert body["dormitory_id"] is None
    assert body["dormitory_affiliation"] is None


@pytest.mark.parametrize(
    ("account_type", "email"),
    [
        ("student", "label-student@university.example"),
        ("employee", "label@staff.example"),
        ("alumni", "label-alumni@university.example"),
        ("former_employee", "label-former@staff.example"),
    ],
)
async def test_type_label_matches_account_type(
    auth: Auth, places: Places, owner: Account, account_type: str, email: str
) -> None:
    subject = await new_account(auth, email, places)
    await auth.db.execute(
        update(User)
        .where(User.id == user_id(subject))
        .values(account_type=account_type)
    )
    await auth.db.commit()

    body = (await view(owner, subject)).json()

    assert body["account_type"] == account_type


@pytest.mark.parametrize("account_type", ["alumni", "former_employee"])
async def test_limited_profile_shows_name_label_rating_only(
    auth: Auth,
    places: Places,
    owner: Account,
    readers: dict[str, Account],
    account_type: str,
) -> None:
    subject = await new_account(auth, "limited@university.example", places)
    await accepted_between(owner, subject, places)
    await auth.db.execute(
        update(User)
        .where(User.id == user_id(subject))
        .values(account_type=account_type)
    )
    await auth.db.commit()

    # Whatever the setting and the relation, nobody sees more.
    for reader in (owner, readers["student"], readers["employee"], subject):
        body = (await view(reader, subject)).json()
        assert body["account_type"] == account_type
        assert body["limited"] is True
        assert body["photo"] is None
        assert body["skills"] is None
        assert body["details"] is None
        assert body["details_hidden"] is False
        for field in (
            "dormitory_id",
            "faculty_id",
            "course",
            "dormitory_affiliation",
            "faculty_affiliation",
        ):
            assert body[field] is None
        reputation = body["reputation"]
        assert reputation["rating_state"] == "few_reviews"
        assert reputation["rating_count"] == 0
        for hidden in (
            "completed_interactions",
            "no_shows",
            "cancelled_after_acceptance",
            "late_cancellations",
            "tags",
        ):
            assert reputation[hidden] is None
    # The reputation endpoint applies the same rule on its own.
    direct = await owner.auth.client.get(
        f"{USERS}/{user_id(subject)}/reputation", headers=owner.headers
    )
    assert direct.status_code == 200
    assert direct.json()["tags"] is None
    assert direct.json()["completed_interactions"] is None
    # Reviews stay public on the limited profile.
    reviews = await owner.auth.client.get(
        f"{USERS}/{user_id(subject)}/reviews", headers=owner.headers
    )
    assert reviews.status_code == 200


async def test_students_setting_shows_details_to_students_only(
    owner: Account, readers: dict[str, Account], places: Places
) -> None:
    assert shows_details(await view(readers["student"], owner))
    for kind in ("employee", "alumni", "former_employee"):
        assert not shows_details(await view(readers[kind], owner)), kind

    # An accepted interaction opens the details in either direction.
    await accepted_between(owner, readers["employee"], places)
    await accepted_between(readers["alumni"], owner, places)
    assert shows_details(await view(readers["employee"], owner))
    assert shows_details(await view(readers["alumni"], owner))
    assert not shows_details(await view(readers["former_employee"], owner))


async def test_related_setting_shows_details_to_accepted_side_only(
    owner: Account, readers: dict[str, Account], places: Places, auth: Auth
) -> None:
    changed = await set_privacy(owner, "related")
    assert changed.status_code == 200, changed.text
    assert changed.json() == {"details_policy": "related"}
    responder = await new_account(auth, "responder@university.example", places)
    # A response that was never accepted is not a shared interaction.
    await accepted_between(owner, responder, places, accepted=False)
    accepted = await new_account(auth, "accepted@university.example", places)
    await accepted_between(owner, accepted, places)

    assert shows_details(await view(accepted, owner))
    assert shows_details(await view(owner, owner))
    assert not shows_details(await view(responder, owner))
    for reader in readers.values():
        assert not shows_details(await view(reader, owner))

    # Back to the default: students see it again.
    assert (await set_privacy(owner, "students")).status_code == 200
    assert shows_details(await view(responder, owner))


async def test_cancelled_after_acceptance_still_counts(
    owner: Account, readers: dict[str, Account], places: Places
) -> None:
    assert (await set_privacy(owner, "related")).status_code == 200
    await seed_interaction(
        owner,
        author_id=user_id(owner),
        participant_id=user_id(readers["student"]),
        city_id=places.moscow,
        status=InteractionStatus.CANCELLED.value,
        accepted=True,
        cancelled_by="participant",
    )
    await owner.auth.db.commit()

    assert shows_details(await view(readers["student"], owner))


async def test_privacy_defaults_and_is_in_me(owner: Account) -> None:
    me = (await owner.me()).json()
    assert me["details_policy"] == "students"
    read = await owner.auth.client.get(
        f"{USERS}/{user_id(owner)}/privacy", headers=owner.headers
    )
    assert read.status_code == 200
    assert read.json() == {"details_policy": "students"}
    assert (await set_privacy(owner, "related")).status_code == 200
    assert (await owner.me()).json()["details_policy"] == "related"
    area_privacy = "/api/v1/me/area-privacy"
    client = owner.auth.client
    assert (await client.get(area_privacy, headers=owner.headers)).json() == {
        "policy": "related"
    }
    updated = await client.put(
        area_privacy,
        headers={"Idempotency-Key": str(uuid4()), **owner.headers},
        json={"policy": "students"},
    )
    assert updated.status_code == 200
    assert (await owner.me()).json()["details_policy"] == "students"
    invalid = await set_privacy(owner, "nobody")
    assert invalid.status_code == 422


async def test_privacy_requires_idempotency_key(owner: Account) -> None:
    response = await owner.auth.client.put(
        f"{USERS}/{user_id(owner)}/privacy",
        json={"details_policy": "related"},
        headers=owner.headers,
    )
    assert response.status_code == 400
    assert response.headers["Content-Type"].startswith("application/problem+json")
    key = str(uuid4())
    for _ in range(2):
        repeated = await owner.auth.client.put(
            f"{USERS}/{user_id(owner)}/privacy",
            json={"details_policy": "related"},
            headers={"Idempotency-Key": key, **owner.headers},
        )
        assert repeated.status_code == 200
    conflict = await owner.auth.client.put(
        f"{USERS}/{user_id(owner)}/privacy",
        json={"details_policy": "students"},
        headers={"Idempotency-Key": key, **owner.headers},
    )
    assert conflict.json()["code"] == "idempotency_key_reused"


@pytest.mark.parametrize(
    "role", ["student", "employee", "alumni", "former_employee", "administrator"]
)
async def test_nobody_changes_foreign_privacy(
    auth: Auth,
    owner: Account,
    readers: dict[str, Account],
    role: str,
) -> None:
    """Matrix: the owner only; every other role, administrators included."""
    if role == "administrator":
        actor = readers["employee"]
        auth.db.add(RoleAssignment(user_id=user_id(actor), role=Role.ADMINISTRATOR))
        await auth.db.commit()
    else:
        actor = readers[role]

    changed = await set_privacy(actor, "related", target=owner)
    read = await actor.auth.client.get(
        f"{USERS}/{user_id(owner)}/privacy", headers=actor.headers
    )

    assert changed.status_code == 403
    assert changed.json()["code"] == "forbidden"
    assert read.status_code == 403
    assert (await owner.me()).json()["details_policy"] == "students"


async def test_unknown_user_and_sign_in(owner: Account, auth: Auth) -> None:
    missing = await owner.auth.client.get(f"{USERS}/{uuid4()}", headers=owner.headers)
    assert missing.status_code == 404
    assert missing.json()["code"] == "not_found"
    anonymous = await auth.client.get(f"{USERS}/{user_id(owner)}")
    assert anonymous.status_code == 401
