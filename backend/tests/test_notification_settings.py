"""Notification settings, quiet hours and external delivery policy."""

import asyncio
from collections.abc import Iterator
from dataclasses import replace
from datetime import UTC, datetime, time
from typing import Any
from uuid import UUID, uuid4

import pytest
import time_machine
from httpx2 import Response
from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncEngine

from campus.core import clock
from campus.modules.identity import User
from campus.modules.notifications import (
    EffectiveSettings,
    MutedChat,
    Notification,
    NotificationSettings,
    notification_consumers,
    notify,
    quiet_hours_active,
    register_channel,
)
from campus.modules.notifications.delivery import NOTIFICATION_TYPES
from campus.modules.realtime import grant_chat_access, revoke_chat_access
from tests.test_chat import ROOT as CHAT_ROOT
from tests.test_chat import create_chat
from tests.test_identity import EMAIL, Auth
from tests.test_listings import auth, borrower, owner, places
from tests.test_notifications import drain, feed, realtime
from tests.test_profile import Account, Places, moscow_profile

__all__ = [
    "auth",
    "borrower",
    "owner",
    "places",
    "realtime",
]

ROOT = "/api/v1/notifications/settings"
NIGHT_IN_MOSCOW = datetime(2026, 1, 15, 20, 30, tzinfo=UTC)  # 23:30 MSK
NOON_IN_MOSCOW = datetime(2026, 1, 15, 9, 0, tzinfo=UTC)  # 12:00 MSK


async def get_settings(account: Account) -> Any:
    response = await account.auth.client.get(ROOT, headers=account.headers)
    assert response.status_code == 200, response.text
    return response.json()


async def patch_settings(
    account: Account, body: dict[str, Any], key: str | None = None
) -> Response:
    return await account.auth.client.patch(
        ROOT,
        json=body,
        headers={"Idempotency-Key": key or str(uuid4()), **account.headers},
    )


async def leave_chat(account: Account, chat_id: str, key: str) -> Response:
    return await account.auth.client.delete(
        f"{CHAT_ROOT}/{chat_id}/membership",
        headers={"Idempotency-Key": key, **account.headers},
    )


async def enqueue(
    auth: Auth,
    account: Account,
    kind: str = "status.changed",
    params: dict[str, Any] | None = None,
) -> UUID:
    event_id = uuid4()
    notify(
        auth.db,
        {UUID(account.tokens["user"]["id"])},
        kind,
        params or {},
        event_id=event_id,
    )
    await auth.db.commit()
    return event_id


@pytest.fixture
def external() -> Iterator[list[UUID]]:
    """A registered external channel; its calls are idempotency keys."""
    calls: list[UUID] = []

    @register_channel("test_settings_external")
    async def adapter(_session: Any, _notification: Notification, key: UUID) -> None:
        calls.append(key)

    yield calls
    notification_consumers.remove("test_settings_external")


async def test_settings_errors_are_documented(auth: Auth) -> None:
    schema = (await auth.client.get("/api/v1/openapi.json")).json()
    operation = schema["paths"][ROOT]["patch"]

    assert {"403", "409"} <= set(operation["responses"])
    for status in ("403", "409"):
        content = operation["responses"][status]["content"]
        assert "application/problem+json" in content

    problem = schema["components"]["schemas"]["Problem"]["properties"]
    assert "current_version" in problem
    assert {
        "notification_chat_forbidden",
        "notification_settings_version_conflict",
    } <= set(problem["code"]["enum"])


async def test_defaults_are_all_enabled_with_quiet_hours(
    auth: Auth, owner: Account
) -> None:
    data = await get_settings(owner)

    assert data["version"] == 0
    assert set(data["types"]) == NOTIFICATION_TYPES
    assert all(data["types"].values())
    assert data["quiet_hours"] == {
        "enabled": True,
        "start": "23:00:00",
        "end": "08:00:00",
    }
    assert data["timezone"] == "Europe/Moscow"
    assert data["muted_chat_ids"] == []
    assert (
        await auth.db.scalar(select(func.count()).select_from(NotificationSettings))
        == 0
    )


async def test_patch_changes_only_given_fields_and_persists(
    auth: Auth, owner: Account
) -> None:
    first = await patch_settings(
        owner,
        {
            "types": {"message.received": False},
            "quiet_hours": {"start": "22:30"},
        },
    )
    assert first.status_code == 200, first.text
    data = first.json()
    assert data["version"] == 1
    assert data["types"]["message.received"] is False
    assert data["types"]["status.changed"] is True
    assert data["quiet_hours"] == {
        "enabled": True,
        "start": "22:30:00",
        "end": "08:00:00",
    }

    second = await patch_settings(
        owner, {"version": 1, "quiet_hours": {"end": "07:00"}}
    )
    assert second.status_code == 200, second.text
    data = second.json()
    assert data["version"] == 2
    assert data["quiet_hours"] == {
        "enabled": True,
        "start": "22:30:00",
        "end": "07:00:00",
    }
    # An omitted type keeps the changed value.
    assert data["types"]["message.received"] is False

    other_device = Account(auth, await auth.login(email=EMAIL, device_id=str(uuid4())))
    assert await get_settings(other_device) == data
    assert (
        await auth.db.scalar(select(func.count()).select_from(NotificationSettings))
        == 1
    )


@pytest.mark.parametrize("role", ["student", "employee", "former_employee"])
async def test_each_role_manages_only_own_settings(
    auth: Auth, places: Places, role: str
) -> None:
    if role == "student":
        account = Account(auth, await auth.login())
        profile = moscow_profile(places)
    elif role == "employee":
        account = Account(auth, await auth.login(email="teacher@staff.example"))
        profile = moscow_profile(places, course=None)
    else:
        account = Account(auth, await auth.login())
        profile = moscow_profile(places, course=None)
        await auth.db.execute(
            update(User)
            .where(User.id == UUID(account.tokens["user"]["id"]))
            .values(account_type="former_employee")
        )
        await auth.db.commit()
    assert (await account.put(profile)).status_code == 200

    assert (await get_settings(account))["version"] == 0
    changed = await patch_settings(account, {"quiet_hours": {"start": "21:00"}})
    assert changed.status_code == 200, changed.text
    assert changed.json()["version"] == 1

    other = Account(auth, await auth.login(email="other@university.example"))
    assert (await other.put(moscow_profile(places))).status_code == 200
    untouched = await get_settings(other)
    assert untouched["version"] == 0
    assert untouched["quiet_hours"]["start"] == "23:00:00"


async def test_only_member_can_mute_chat(
    auth: Auth, owner: Account, borrower: Account
) -> None:
    owner_id = UUID(owner.tokens["user"]["id"])
    borrower_id = UUID(borrower.tokens["user"]["id"])
    own_chat, foreign_chat = uuid4(), uuid4()
    await grant_chat_access(auth.db, own_chat, owner_id)
    await grant_chat_access(auth.db, foreign_chat, borrower_id)
    await auth.db.commit()

    version = (await get_settings(owner))["version"]
    muted = await patch_settings(
        owner, {"version": version, "muted_chat_ids": [str(own_chat)]}
    )
    assert muted.status_code == 200, muted.text
    assert muted.json()["muted_chat_ids"] == [str(own_chat)]

    version = (await get_settings(owner))["version"]
    forbidden = await patch_settings(
        owner, {"version": version, "muted_chat_ids": [str(foreign_chat)]}
    )
    assert forbidden.status_code == 403
    assert forbidden.headers["content-type"] == "application/problem+json"
    assert forbidden.json()["code"] == "notification_chat_forbidden"

    borrower_version = (await get_settings(borrower))["version"]
    foreign_attempt = await patch_settings(
        borrower,
        {"version": borrower_version, "muted_chat_ids": [str(own_chat)]},
    )
    assert foreign_attempt.status_code == 403

    version = (await get_settings(owner))["version"]
    unmuted = await patch_settings(owner, {"version": version, "muted_chat_ids": []})
    assert unmuted.status_code == 200
    assert await auth.db.scalar(select(func.count()).select_from(MutedChat)) == 0
    await revoke_chat_access(auth.db, own_chat, owner_id)
    await auth.db.commit()
    version = (await get_settings(owner))["version"]
    revoked = await patch_settings(
        owner, {"version": version, "muted_chat_ids": [str(own_chat)]}
    )
    assert revoked.status_code == 403


async def test_mute_replacement_requires_current_version(
    auth: Auth, owner: Account
) -> None:
    chat_id = uuid4()
    await grant_chat_access(auth.db, chat_id, UUID(owner.tokens["user"]["id"]))
    await auth.db.commit()

    missing = await patch_settings(owner, {"muted_chat_ids": [str(chat_id)]})
    assert missing.status_code == 422
    assert missing.json()["code"] == "validation_failed"
    assert missing.json()["errors"][0]["code"] == "notification_version_required"

    # A version from before another change is rejected instead of dropping
    # the mute the other request added.
    await patch_settings(owner, {"version": 0, "types": {"status.changed": False}})
    stale = await patch_settings(owner, {"version": 0, "muted_chat_ids": []})
    assert stale.status_code == 409
    assert stale.json()["code"] == "notification_settings_version_conflict"
    assert stale.json()["current_version"] == 1

    current = (await get_settings(owner))["version"]
    muted = await patch_settings(
        owner, {"version": current, "muted_chat_ids": [str(chat_id)]}
    )
    assert muted.status_code == 200, muted.text
    assert muted.json()["muted_chat_ids"] == [str(chat_id)]


async def test_leaving_muted_chat_keeps_other_mutes_editable(
    auth: Auth, owner: Account, borrower: Account
) -> None:
    chat = await create_chat(owner, borrower)
    assert chat.status_code == 201, chat.text
    leaving = chat.json()["id"]
    other = uuid4()
    await grant_chat_access(auth.db, other, UUID(owner.tokens["user"]["id"]))
    await auth.db.commit()
    muted = await patch_settings(
        owner, {"version": 0, "muted_chat_ids": [leaving, str(other)]}
    )
    assert muted.status_code == 200, muted.text

    assert (await leave_chat(owner, leaving, str(uuid4()))).status_code == 204
    current = await get_settings(owner)
    assert current["version"] == 2
    assert current["muted_chat_ids"] == [str(other)]
    assert list(await auth.db.scalars(select(MutedChat.chat_id))) == [other]

    saved = await patch_settings(owner, {"version": 2, "muted_chat_ids": []})
    assert saved.status_code == 200, saved.text
    assert saved.json()["muted_chat_ids"] == []
    assert saved.json()["version"] == 3
    denied = await patch_settings(owner, {"version": 3, "muted_chat_ids": [leaving]})
    assert denied.status_code == 403
    assert denied.json()["code"] == "notification_chat_forbidden"


@pytest.mark.parametrize("has_revoked_grant", [False, True])
async def test_legacy_mute_is_hidden_and_pruned_on_save(
    auth: Auth, owner: Account, *, has_revoked_grant: bool
) -> None:
    user_id = UUID(owner.tokens["user"]["id"])
    stale, active = uuid4(), uuid4()
    await grant_chat_access(auth.db, active, user_id)
    if has_revoked_grant:
        await grant_chat_access(auth.db, stale, user_id)
        await revoke_chat_access(auth.db, stale, user_id)
    await auth.db.commit()
    muted = await patch_settings(owner, {"version": 0, "muted_chat_ids": [str(active)]})
    assert muted.status_code == 200, muted.text
    auth.db.add(MutedChat(user_id=user_id, chat_id=stale))
    await auth.db.commit()

    current = await get_settings(owner)
    assert current["version"] == 1
    assert current["muted_chat_ids"] == [str(active)]
    # A client that cached the old list can still unmute the active chat.
    saved = await patch_settings(owner, {"version": 1, "muted_chat_ids": [str(stale)]})
    assert saved.status_code == 200, saved.text
    assert saved.json()["muted_chat_ids"] == []
    assert saved.json()["version"] == 2
    assert await auth.db.scalar(select(func.count()).select_from(MutedChat)) == 0


@pytest.mark.parametrize("already_muted", [False, True])
async def test_concurrent_leave_and_settings_save_preserve_version_and_replay(
    auth: Auth, owner: Account, borrower: Account, *, already_muted: bool
) -> None:
    chat = await create_chat(owner, borrower)
    assert chat.status_code == 201, chat.text
    chat_id = chat.json()["id"]
    if already_muted:
        initial = await patch_settings(
            owner, {"version": 0, "muted_chat_ids": [chat_id]}
        )
        assert initial.status_code == 200, initial.text
    version = int(already_muted)
    payload = {
        "version": version,
        "types": {"status.changed": False},
        "muted_chat_ids": [chat_id],
    }
    leave_key, patch_key = str(uuid4()), str(uuid4())

    async with asyncio.timeout(10):
        left, saved = await asyncio.gather(
            leave_chat(owner, chat_id, leave_key),
            patch_settings(owner, payload, key=patch_key),
        )
    assert left.status_code == 204, left.text
    current = await get_settings(owner)
    assert current["muted_chat_ids"] == []
    assert await auth.db.scalar(select(func.count()).select_from(MutedChat)) == 0

    if saved.status_code == 200:
        assert saved.json()["version"] == version + 1
        assert current["version"] == version + 2
    elif already_muted:
        assert saved.status_code == 409, saved.text
        assert saved.json()["current_version"] == current["version"] == 2
    else:
        assert saved.status_code == 403, saved.text
        assert saved.json()["code"] == "notification_chat_forbidden"
        assert current["version"] == 0

    replay_leave = await leave_chat(owner, chat_id, leave_key)
    assert replay_leave.headers["Idempotent-Replayed"] == "true"
    replay_save = await patch_settings(owner, payload, key=patch_key)
    assert replay_save.status_code == saved.status_code
    if saved.status_code == 200:
        assert replay_save.headers["Idempotent-Replayed"] == "true"
        assert replay_save.json() == saved.json()
    else:
        assert replay_save.json()["code"] == saved.json()["code"]
    assert await get_settings(owner) == current


async def test_unknown_type_and_invalid_quiet_hours(
    owner: Account,
) -> None:
    unknown = await patch_settings(owner, {"types": {"not.a.type": False}})
    assert unknown.status_code == 422
    assert unknown.headers["content-type"] == "application/problem+json"
    assert unknown.json()["code"] == "notification_type_unknown"

    assert (
        await patch_settings(owner, {"quiet_hours": {"start": "22:00"}})
    ).status_code == 200
    empty = await patch_settings(owner, {"quiet_hours": {"end": "22:00"}})
    assert empty.status_code == 422
    assert empty.json()["code"] == "notification_quiet_hours_invalid"
    data = await get_settings(owner)
    assert data["quiet_hours"]["start"] == "22:00:00"
    assert data["quiet_hours"]["end"] == "08:00:00"

    aware = await patch_settings(owner, {"quiet_hours": {"start": "22:00:00+03:00"}})
    assert aware.status_code == 422
    assert aware.json()["code"] == "validation_failed"
    assert aware.json()["errors"][0]["code"] == "quiet_hours_offset"
    assert (
        aware.json()["errors"][0]["detail"]
        == "Укажите время без смещения часового пояса."
    )


async def test_idempotent_repeat_and_concurrent_stale_edit(
    auth: Auth, owner: Account
) -> None:
    key = str(uuid4())
    body = {"types": {"status.changed": False}}
    first = await patch_settings(owner, body, key=key)
    assert first.status_code == 200, first.text
    assert first.json()["version"] == 1

    replay = await patch_settings(owner, body, key=key)
    assert replay.status_code == 200
    assert replay.json() == first.json()
    assert replay.headers["Idempotent-Replayed"] == "true"

    reused = await patch_settings(owner, {"quiet_hours": {"enabled": False}}, key=key)
    assert reused.status_code == 422
    assert reused.json()["code"] == "idempotency_key_reused"

    async def change(payload: dict[str, Any]) -> Any:
        return await patch_settings(owner, {"version": 1, **payload})

    results = await asyncio.gather(
        change({"types": {"message.received": False}}),
        change({"quiet_hours": {"start": "22:00"}}),
    )
    assert sorted(result.status_code for result in results) == [200, 409]
    loser = next(result for result in results if result.status_code == 409)
    assert loser.headers["content-type"] == "application/problem+json"
    assert loser.json()["code"] == "notification_settings_version_conflict"
    assert loser.json()["current_version"] == 2

    data = await get_settings(owner)
    assert data["version"] == 2
    assert (
        sum(
            [
                data["types"]["message.received"] is False,
                data["quiet_hours"]["start"] == "22:00:00",
            ]
        )
        == 1
    )
    assert (
        await auth.db.scalar(select(func.count()).select_from(NotificationSettings))
        == 1
    )

    # Repeating equal settings with a new key is not a new version.
    unchanged = await patch_settings(
        owner,
        {"types": {"message.received": data["types"]["message.received"]}},
    )
    assert unchanged.status_code == 200
    assert unchanged.json()["version"] == 2


QUIET = EffectiveSettings(
    version=1,
    disabled_types=frozenset(),
    browser_disabled_types=frozenset(),
    quiet_hours_enabled=True,
    quiet_hours_start=time(23, 0),
    quiet_hours_end=time(8, 0),
    muted_chats=frozenset(),
)


@pytest.mark.parametrize(
    ("utc_hour", "utc_minute", "expected"),
    [
        (19, 59, False),  # 22:59
        (20, 0, True),  # 23:00
        (23, 59, True),  # 02:59, across midnight
        (4, 59, True),  # 07:59
        (5, 0, False),  # 08:00
        (12, 0, False),
    ],
)
def test_quiet_hours_boundaries_in_city_time(
    utc_hour: int, utc_minute: int, expected: bool
) -> None:
    moment = datetime(2026, 1, 15, utc_hour, utc_minute, tzinfo=UTC)

    assert quiet_hours_active(moment, QUIET, "Europe/Moscow") is expected


def test_disabled_quiet_hours_are_never_active() -> None:
    current = replace(QUIET, quiet_hours_enabled=False)

    assert not quiet_hours_active(NIGHT_IN_MOSCOW, current, "Europe/Moscow")


async def test_quiet_hours_suppress_external_but_keep_feed(
    auth: Auth,
    owner: Account,
    engine: AsyncEngine,
    realtime: list[Any],
    external: list[UUID],
) -> None:
    with time_machine.travel(NIGHT_IN_MOSCOW, tick=False):
        await enqueue(auth, owner)
        await drain(engine, auth)
    assert external == []
    assert len(realtime) == 1
    assert len((await feed(owner))["items"]) == 1

    with time_machine.travel(NOON_IN_MOSCOW, tick=False):
        await enqueue(auth, owner)
        await drain(engine, auth)
    assert len(external) == 1
    assert len(realtime) == 2
    assert len((await feed(owner))["items"]) == 2


async def test_disabled_quiet_hours_deliver_at_night(
    auth: Auth, owner: Account, engine: AsyncEngine, external: list[UUID]
) -> None:
    with time_machine.travel(NIGHT_IN_MOSCOW, tick=False):
        changed = await patch_settings(owner, {"quiet_hours": {"enabled": False}})
        assert changed.status_code == 200, changed.text
        await enqueue(auth, owner)
        await drain(engine, auth)

    assert len(external) == 1


async def test_important_event_passes_quiet_hours(
    auth: Auth, owner: Account, engine: AsyncEngine, external: list[UUID]
) -> None:
    with time_machine.travel(NIGHT_IN_MOSCOW, tick=False):
        await enqueue(auth, owner, kind="listing.offer")
        await drain(engine, auth)

    assert len(external) == 1
    important = await auth.db.scalar(select(Notification.important))
    assert important is True


async def test_disabled_type_and_muted_chat_suppress_external(
    auth: Auth,
    owner: Account,
    engine: AsyncEngine,
    external: list[UUID],
) -> None:
    chat_id = uuid4()
    await grant_chat_access(auth.db, chat_id, UUID(owner.tokens["user"]["id"]))
    await auth.db.commit()

    with time_machine.travel(NOON_IN_MOSCOW, tick=False):
        disabled = await patch_settings(owner, {"types": {"status.changed": False}})
        assert disabled.status_code == 200, disabled.text
        await enqueue(auth, owner)
        await drain(engine, auth)
        assert external == []
        assert len((await feed(owner))["items"]) == 1

        version = (await get_settings(owner))["version"]
        muted = await patch_settings(
            owner, {"version": version, "muted_chat_ids": [str(chat_id)]}
        )
        assert muted.status_code == 200, muted.text
        await enqueue(
            auth, owner, kind="message.received", params={"chat_id": str(chat_id)}
        )
        await drain(engine, auth)
        with time_machine.travel(
            clock.now() + auth.settings.notification_group_window, tick=False
        ):
            await drain(engine, auth)
        assert external == []
        assert len((await feed(owner))["items"]) == 2

        version = (await get_settings(owner))["version"]
        unmuted = await patch_settings(
            owner, {"version": version, "muted_chat_ids": []}
        )
        assert unmuted.status_code == 200, unmuted.text
        await enqueue(
            auth, owner, kind="message.received", params={"chat_id": str(chat_id)}
        )
        await drain(engine, auth)
        with time_machine.travel(
            clock.now() + auth.settings.notification_group_window, tick=False
        ):
            await drain(engine, auth)

    assert len(external) == 1


async def test_quiet_hours_follow_city_timezone_change(
    auth: Auth,
    owner: Account,
    places: Places,
    engine: AsyncEngine,
    external: list[UUID],
) -> None:
    # 19:30 UTC is 22:30 in Moscow but 00:30 in Perm.
    evening = datetime(2026, 1, 15, 19, 30, tzinfo=UTC)
    with time_machine.travel(evening, tick=False):
        await enqueue(auth, owner)
        await drain(engine, auth)
        assert len(external) == 1

        moved = await owner.put(
            {
                "city_id": str(places.perm),
                "dormitory_id": str(places.perm_dormitory),
                "faculty_id": str(places.perm_faculty),
                "course": 2,
            }
        )
        assert moved.status_code == 200, moved.text
        await enqueue(auth, owner)
        await drain(engine, auth)

    assert len(external) == 1
    assert (await get_settings(owner))["timezone"] == "Asia/Yekaterinburg"


async def test_timezone_falls_back_until_profile_has_a_city(auth: Auth) -> None:
    account = Account(auth, await auth.login())

    assert (await get_settings(account))["timezone"] == "Europe/Moscow"
