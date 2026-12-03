"""Annual status acceptance over HTTP and scheduled transactions on PostgreSQL."""

import asyncio
import re
from datetime import UTC, datetime
from uuid import uuid4

import pytest
import time_machine
from sqlalchemy import select

from campus.core.audit import AuditRecord
from campus.core.config import Settings
from campus.core.outbox import OutboxMessage
from campus.modules.identity import Role, RoleAssignment, User
from campus.modules.identity.annual_status import (
    BACKUP_HINT,
    DEFERRED_SUBJECT,
    REMINDER_SUBJECT,
    TRANSITION_DEFERRED,
    TRANSITION_SUBJECT,
    confirmation_deadline,
    process_annual_status,
)
from campus.modules.identity.role_management import REVOKE
from tests import test_profile
from tests.affiliation_helpers import account_id, confirm_areas
from tests.test_identity import DEVICE, EMAIL, Auth
from tests.test_profile import Account, Places, moscow_profile
from tests.test_secondary_emails import add, call

auth = test_profile.auth
places = test_profile.places

BEFORE = "2026-08-31T18:00:00Z"
OPEN = "2026-08-31T21:00:00Z"
CLOSE = "2026-10-31T21:00:00Z"
STAFF = "teacher@staff.example"
BACKUP = "backup@personal.example"
STATUS = "/annual-status"


def test_confirmation_window_uses_shared_calendar_settings() -> None:
    settings = Settings(
        status_window_start=(2, 10),
        status_window_end=(3, 4),
        notification_default_timezone="Asia/Yekaterinburg",
    )
    created = datetime(2025, 8, 1, tzinfo=UTC)
    user = User(account_type="student", created_at=created)
    with time_machine.travel("2026-02-09T18:59:59Z", tick=False) as time:
        assert confirmation_deadline(user, settings, None) is None
        time.move_to("2026-02-09T19:00:00Z")
        assert confirmation_deadline(user, settings, None) == datetime(
            2026, 3, 4, 19, tzinfo=UTC
        )
        time.move_to("2026-03-04T19:00:00Z")
        assert confirmation_deadline(user, settings, None) is None


async def run_jobs(auth: Auth, *, reminders: bool = False) -> None:
    await process_annual_status(
        auth.app.state.session_factory,
        auth.settings.model_copy(update={"default_locale": "en"}),
        reminders=reminders,
    )


async def refresh(account: Account) -> Account:
    response = await account.auth.post(
        "/token/refresh",
        {"device_id": DEVICE, "refresh_token": account.tokens["refresh_token"]},
    )
    assert response.status_code == 200, response.text
    return Account(account.auth, response.json())


async def mail(auth: Auth, subject: str) -> dict[str, list[str]]:
    messages: dict[str, list[str]] = {}
    for payload in await auth.db.scalars(
        select(OutboxMessage.payload).where(
            OutboxMessage.payload["subject"].astext == subject
        )
    ):
        messages.setdefault(payload["to"], []).append(payload["text"])
    await auth.db.rollback()
    return messages


async def test_local_windows_and_one_reminder_per_phase(
    auth: Auth, places: Places
) -> None:
    with time_machine.travel(BEFORE, tick=False) as time:
        moscow = Account(auth, await auth.login())
        perm = Account(auth, await auth.login(email=STAFF))
        assert (await moscow.put(moscow_profile(places))).status_code == 200
        assert (
            await perm.put(
                moscow_profile(
                    places,
                    city_id=str(places.perm),
                    dormitory_id=None,
                    faculty_id=str(places.perm_faculty),
                    course=None,
                )
            )
        ).status_code == 200
        assert (await add(auth, perm.tokens, BACKUP, "backup")).status_code == 201
        assert (await moscow.me()).json()["annual_status_confirmation"] is None
        await run_jobs(auth, reminders=True)
        assert await mail(auth, REMINDER_SUBJECT) == {}

        time.move_to("2026-08-31T19:00:00Z")
        perm = await refresh(perm)
        moscow = await refresh(moscow)
        assert (await perm.me()).json()["annual_status_confirmation"] == {
            "deadline": "2026-10-31T19:00:00Z",
            "timezone": "Asia/Yekaterinburg",
        }
        assert (await moscow.me()).json()["annual_status_confirmation"] is None
        await run_jobs(auth, reminders=True)
        assert set(await mail(auth, REMINDER_SUBJECT)) == {STAFF}

        time.move_to(OPEN)
        moscow = await refresh(moscow)
        await asyncio.gather(
            run_jobs(auth, reminders=True), run_jobs(auth, reminders=True)
        )
        opening = await mail(auth, REMINDER_SUBJECT)
        assert len(opening[EMAIL]) == len(opening[STAFF]) == 1
        assert BACKUP_HINT in opening[EMAIL][0]
        assert BACKUP_HINT not in opening[STAFF][0]
        assert (await moscow.me()).json()["annual_status_confirmation"] == {
            "deadline": "2026-10-31T21:00:00Z",
            "timezone": "Europe/Moscow",
        }

        time.move_to("2026-10-24T19:00:00Z")
        await run_jobs(auth, reminders=True)
        assert len((await mail(auth, REMINDER_SUBJECT))[STAFF]) == 2
        assert len((await mail(auth, REMINDER_SUBJECT))[EMAIL]) == 1
        time.move_to("2026-10-24T21:00:00Z")
        await run_jobs(auth, reminders=True)
        await run_jobs(auth, reminders=True)
        assert len((await mail(auth, REMINDER_SUBJECT))[EMAIL]) == 2


async def test_registration_and_sign_in_proof_preserve_roles(auth: Auth) -> None:
    with time_machine.travel(BEFORE, tick=False) as time:
        old = Account(auth, await auth.login())
        assert (await add(auth, old.tokens, BACKUP, "backup")).status_code == 201
        for role in (Role.ADMINISTRATOR, Role.MODERATOR):
            auth.db.add(RoleAssignment(user_id=account_id(old), role=role))
        await auth.db.commit()

        time.move_to(OPEN)
        backup_login = await auth.login(email=BACKUP)
        assert backup_login["user"]["annual_status_confirmation"] is not None
        campus_login = await auth.login()
        assert campus_login["user"]["annual_status_confirmation"] is None
        new = Account(auth, await auth.login(email=STAFF))
        assert new.tokens["user"]["annual_status_confirmation"] is None
        await run_jobs(auth, reminders=True)
        assert await mail(auth, REMINDER_SUBJECT) == {}

        time.move_to(CLOSE)
        await run_jobs(auth)
        assert set(await auth.db.scalars(select(RoleAssignment.role))) == {
            Role.ADMINISTRATOR,
            Role.MODERATOR,
        }
        assert await mail(auth, TRANSITION_SUBJECT) == {}


async def test_parallel_transitions_defer_and_retry_the_last_admin(  # noqa: PLR0915
    auth: Auth, places: Places
) -> None:
    with time_machine.travel(BEFORE, tick=False) as time:
        first = Account(auth, await auth.login())
        assert (await first.put(moscow_profile(places))).status_code == 200
        await confirm_areas(first)
        auth.db.add_all(
            [
                RoleAssignment(user_id=account_id(first), role=Role.ADMINISTRATOR),
                RoleAssignment(user_id=account_id(first), role=Role.MODERATOR),
                RoleAssignment(
                    user_id=account_id(first),
                    role=Role.HEADMAN,
                    dormitory_id=places.dubki,
                ),
            ]
        )
        await auth.db.commit()
        employee = Account(auth, await auth.login(email=STAFF))

        time.move_to(CLOSE)
        await run_jobs(auth)
        await run_jobs(auth)
        deferred = await mail(auth, DEFERRED_SUBJECT)
        assert {email: len(messages) for email, messages in deferred.items()} == {
            EMAIL: 2
        }
        assert len((await mail(auth, TRANSITION_SUBJECT))[STAFF]) == 1
        assert await auth.db.scalar(
            select(RoleAssignment.id)
            .where(RoleAssignment.user_id == account_id(first))
            .limit(1)
        )
        warnings = (
            await auth.db.scalars(
                select(AuditRecord).where(AuditRecord.action == TRANSITION_DEFERRED)
            )
        ).all()
        assert len(warnings) == 2
        assert all(
            row.actor_id is None and row.object_id == account_id(first)
            for row in warnings
        )

        # A second administrator lapsing in the next cycle competes with the
        # first administrator's deferred transition.
        time.move_to("2026-11-01T00:00:00Z")
        second = Account(auth, await auth.login(email="other@university.example"))
        auth.db.add(RoleAssignment(user_id=account_id(second), role=Role.ADMINISTRATOR))
        await auth.db.commit()
        time.move_to("2027-11-01T00:00:00Z")
        await asyncio.gather(run_jobs(auth), run_jobs(auth))
        admins = (
            await auth.db.scalars(
                select(RoleAssignment.user_id).where(
                    RoleAssignment.role == Role.ADMINISTRATOR
                )
            )
        ).all()
        assert len(admins) == 1
        assert admins[0] in {account_id(first), account_id(second)}
        await auth.db.rollback()

        confirmed = Account(
            auth, await auth.login(email="confirmed@university.example")
        )
        auth.db.add(
            RoleAssignment(user_id=account_id(confirmed), role=Role.ADMINISTRATOR)
        )
        await auth.db.commit()
        await run_jobs(auth)
        await run_jobs(auth)
        notices = await mail(auth, TRANSITION_SUBJECT)
        assert {email: len(messages) for email, messages in notices.items()} == {
            EMAIL: 1,
            STAFF: 1,
            "other@university.example": 1,
        }
        auth.db.expire_all()
        former = await auth.db.get(User, account_id(employee))
        graduate = await auth.db.get(User, account_id(first))
        assert former is not None
        assert former.account_type == "former_employee"
        assert graduate is not None
        assert graduate.account_type == "alumni"
        audits = (
            await auth.db.scalars(
                select(AuditRecord).where(AuditRecord.action == REVOKE)
            )
        ).all()
        assert len(audits) == 4
        assert all(row.actor_id is None for row in audits)
        await auth.db.rollback()

        campus_login = Account(
            auth, await auth.login(email=EMAIL, device_id=str(uuid4()))
        )
        assert campus_login.tokens["user"]["account_type"] == "student"
        assert campus_login.tokens["user"]["roles"] == []
        assert campus_login.tokens["user"]["dormitory_affiliation"] == "revoked"
        assert campus_login.tokens["user"]["faculty_affiliation"] == "revoked"
        assert (await auth.login(email=STAFF))["user"]["account_type"] == "employee"


@pytest.mark.parametrize("when", [OPEN, CLOSE])
async def test_authenticated_code_proof_is_bound_to_owned_corporate_address(
    auth: Auth, when: str
) -> None:
    with time_machine.travel(BEFORE, tick=False) as time:
        account = Account(auth, await auth.login())
        assert (await add(auth, account.tokens, BACKUP, "backup")).status_code == 201
        other = "other@university.example"
        await auth.login(email=other, device_id=str(uuid4()))
        time.move_to(when)
        if when == CLOSE:
            await run_jobs(auth)
        account = Account(auth, await auth.login(email=BACKUP))
        account = await refresh(account)
        tokens = account.tokens
        account_type = "alumni" if when == CLOSE else "student"
        assert tokens["user"]["account_type"] == account_type
        assert (await account.me()).json()["account_type"] == account_type
        assert (tokens["user"]["annual_status_confirmation"] is not None) == (
            when == OPEN
        )

        for email in (BACKUP, other):
            rejected = await call(
                auth, tokens, "POST", STATUS + "/codes", {"email": email}
            )
            assert rejected.status_code == 404
            assert rejected.json()["code"] == "email_not_found"
        request = await call(auth, tokens, "POST", STATUS + "/codes", {"email": EMAIL})
        assert request.status_code == 202
        message = await auth.db.scalar(
            select(OutboxMessage.payload).order_by(OutboxMessage.id.desc()).limit(1)
        )
        assert message is not None
        match = re.search(r"\b[0-9]{6}\b", message["text"])
        assert match is not None
        await auth.db.rollback()

        key = str(uuid4())
        data = {"email": EMAIL, "code": match[0]}
        for _ in range(2):
            assert (
                await call(auth, tokens, "POST", STATUS, data, key=key)
            ).status_code == 204
        assert (await call(auth, tokens, "POST", STATUS, data)).status_code == 401
        status = (await account.me()).json()
        assert status["account_type"] == "student"
        assert status["annual_status_confirmation"] is None
        rotated = await auth.post(
            "/token/refresh",
            {"device_id": DEVICE, "refresh_token": tokens["refresh_token"]},
        )
        assert rotated.status_code == 200
        assert rotated.json()["user"]["annual_status_confirmation"] is None
