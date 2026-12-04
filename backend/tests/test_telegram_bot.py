"""Exercise Telegram commands and outbox delivery against an in-process Bot API."""

import json
from asyncio import gather
from datetime import timedelta
from typing import Any
from urllib.parse import parse_qs, urlparse
from uuid import UUID, uuid4

import httpx2
import pytest
import time_machine
from pydantic import AnyHttpUrl, SecretStr
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncEngine

from campus.core import clock
from campus.core.audit import AuditRecord
from campus.core.config import Settings
from campus.core.db import create_session_factory
from campus.core.jobs import JobInfo
from campus.core.outbox import OutboxMessage, outbox_handlers, process_outbox
from campus.core.telegram_bot import TelegramBotApi
from campus.modules.identity import TelegramLink
from campus.modules.identity import telegram_updates as updates
from campus.modules.notifications import Notification, notify
from campus.modules.notifications import telegram_delivery as delivery
from tests.test_identity import Auth
from tests.test_listings import auth, borrower, owner, places
from tests.test_profile import Account
from tests.test_push import drain, set_consent
from tests.test_telegram_mini_app import BOT_TOKEN, signed_launch

__all__ = ["auth", "borrower", "owner", "places"]

STATUS = "/api/v1/me/telegram-bot"
WEBHOOK = "/api/v1/telegram/webhook"
SECRET = "fixture-webhook-secret"  # noqa: S105
WEBHOOK_HEADER = "X-Telegram-Bot-Api-Secret-Token"
TOPIC = "notifications.channel.telegram"


class FakeBotApi:
    def __init__(self) -> None:
        self.calls: list[dict[str, Any]] = []
        self.failures: list[int] = []

    def handle(self, request: httpx2.Request) -> httpx2.Response:
        assert request.method == "POST"
        assert request.url.host == "bot-api.example"
        assert request.url.path == f"/bot{BOT_TOKEN}/sendMessage"
        self.calls.append(json.loads(request.content))
        if self.failures:
            status = self.failures.pop(0)
            return httpx2.Response(status, json={"ok": False, "error_code": status})
        return httpx2.Response(200, json={"ok": True, "result": {"message_id": 1}})

    def client(self, settings: Settings) -> TelegramBotApi:
        return TelegramBotApi(settings, transport=httpx2.MockTransport(self.handle))


@pytest.fixture
def bot(auth: Auth, monkeypatch: pytest.MonkeyPatch) -> FakeBotApi:
    settings = Settings(
        **auth.settings.model_dump(
            exclude={
                "telegram_bot_token",
                "telegram_bot_username",
                "telegram_webhook_secret",
                "telegram_bot_api_url",
                "telegram_web_app_url",
            }
        ),
        telegram_bot_token=SecretStr(BOT_TOKEN),
        telegram_bot_username="campus_fixture_bot",
        telegram_webhook_secret=SecretStr(SECRET),
        telegram_bot_api_url=AnyHttpUrl("http://bot-api.example"),
        telegram_web_app_url=AnyHttpUrl("https://campus.example/"),
    )
    auth.app.state.settings = settings
    fake = FakeBotApi()
    monkeypatch.setattr(updates, "TelegramBotApi", fake.client)
    monkeypatch.setattr(delivery, "TelegramBotApi", fake.client)
    monkeypatch.setattr(delivery, "get_settings", lambda: settings)
    return fake


def user_id(account: Account) -> UUID:
    return UUID(account.tokens["user"]["id"])


def headers(account: Account) -> dict[str, str]:
    return {**account.headers, "Idempotency-Key": str(uuid4())}


async def mutate(
    account: Account, suffix: str, data: dict[str, str] | None = None
) -> httpx2.Response:
    return await account.auth.client.post(
        STATUS + suffix, headers=headers(account), json=data
    )


async def issue(account: Account) -> str:
    response = await mutate(account, "/link")
    assert response.status_code == 200, response.text
    link = response.json()["url"]
    assert isinstance(link, str)
    url = urlparse(link)
    assert url.netloc == "t.me"
    assert url.path == "/campus_fixture_bot"
    return parse_qs(url.query)["start"][0]


async def command(  # noqa: PLR0913 - per-update test inputs
    auth: Auth,
    text: str,
    *,
    sender: int = 101,
    update_id: int = 1,
    secret: str | None = SECRET,
    chat_type: str = "private",
) -> httpx2.Response:
    return await auth.client.post(
        WEBHOOK,
        headers={WEBHOOK_HEADER: secret} if secret else {},
        json={
            "update_id": update_id,
            "message": {
                "chat": {"id": sender, "type": chat_type},
                "from": {"id": sender, "language_code": "en"},
                "text": text,
            },
        },
    )


async def claim(auth: Auth, bot: FakeBotApi, token: str, update_id: int = 1) -> str:
    response = await command(auth, f"/start {token}", update_id=update_id)
    assert response.status_code == 204, response.text
    reply = bot.calls[-1]["text"]
    assert reply.startswith("Enter this code"), reply
    return str(reply.rsplit(" ", 1)[-1])


async def published(auth: Auth, account: Account) -> Notification:
    await auth.db.rollback()
    notification = await auth.db.scalar(
        select(Notification)
        .where(Notification.recipient_id == user_id(account))
        .order_by(Notification.sequence.desc())
        .limit(1)
    )
    assert notification is not None
    return notification


async def enqueue(auth: Auth, account: Account, message: str) -> None:
    await auth.db.rollback()
    notify(
        auth.db,
        {user_id(account)},
        "status.changed",
        {},
        message=message,
        important=True,
    )
    await auth.db.commit()


async def test_secret_expiry_and_known_identity(
    auth: Auth, owner: Account, borrower: Account, bot: FakeBotApi
) -> None:
    assert (await mutate(owner, "/link")).status_code == 403
    await set_consent(auth, owner, True)
    mini_app = await auth.client.put(
        "/api/v1/me/telegram",
        headers=headers(owner),
        json={"init_data": signed_launch(101)},
    )
    assert mini_app.status_code == 204, mini_app.text
    token = await issue(owner)
    for secret in (None, "wrong"):
        response = await command(auth, f"/start {token}", secret=secret)
        assert response.status_code == 401
        assert response.json()["code"] == "telegram_webhook_unauthorized"
    assert (
        await command(auth, f"/start {token}", chat_type="group")
    ).status_code == 204
    assert not bot.calls

    assert (await command(auth, f"/start {token}", sender=202)).status_code == 204
    assert "invalid" in bot.calls[-1]["text"]
    assert (await command(auth, f"/start {token}", update_id=2)).status_code == 204
    assert bot.calls[-1]["text"] == "Campus notifications are connected."
    count = len(bot.calls)
    assert (await command(auth, f"/start {token}", update_id=2)).status_code == 204
    assert len(bot.calls) == count
    assert (await command(auth, f"/start {token}", update_id=3)).status_code == 204
    assert "already used" in bot.calls[-1]["text"]

    await set_consent(auth, borrower, True)
    expired = await issue(borrower)
    with time_machine.travel(clock.now() + timedelta(minutes=11)):
        assert (
            await command(auth, f"/start {expired}", sender=202, update_id=4)
        ).status_code == 204
    assert "expired" in bot.calls[-1]["text"]
    assert (await command(auth, "/stop", update_id=5)).status_code == 204
    await auth.db.rollback()
    link = await auth.db.get(TelegramLink, user_id(owner))
    assert link is not None
    assert link.mini_app_linked
    assert link.bot_chat_id is None


async def test_first_link_requires_owner_confirmation_and_serializes(
    auth: Auth, owner: Account, borrower: Account, bot: FakeBotApi
) -> None:
    await set_consent(auth, owner, True)
    await set_consent(auth, borrower, True)
    key = headers(owner)
    first = await auth.client.post(STATUS + "/link", headers=key)
    repeat = await auth.client.post(STATUS + "/link", headers=key)
    assert first.json() == repeat.json()
    owner_token = parse_qs(urlparse(first.json()["url"]).query)["start"][0]

    owner_code = await claim(auth, bot, owner_token)
    borrower_code = await claim(auth, bot, await issue(borrower), update_id=2)
    wrong = await mutate(borrower, "/confirm", {"code": owner_code})
    assert wrong.status_code == 409
    assert wrong.json()["code"] == "telegram_bot_link_invalid"

    confirmations = await gather(
        mutate(owner, "/confirm", {"code": owner_code}),
        mutate(borrower, "/confirm", {"code": borrower_code}),
    )
    assert sorted(item.status_code for item in confirmations) == [204, 409]
    winner = owner if confirmations[0].status_code == 204 else borrower
    status = await auth.client.get(STATUS, headers=winner.headers)
    assert status.json()["linked"]
    mini_path = "/api/v1/me/telegram"
    mini_status = await auth.client.get(mini_path, headers=winner.headers)
    assert not mini_status.json()["linked"]
    upgrade = await auth.client.put(
        mini_path,
        headers=headers(winner),
        json={"init_data": signed_launch(101)},
    )
    assert upgrade.status_code == 204, upgrade.text
    loser = borrower if winner is owner else owner
    conflict = await auth.client.put(
        mini_path,
        headers=headers(loser),
        json={"init_data": signed_launch(101)},
    )
    assert conflict.status_code == 409, conflict.text
    assert conflict.json()["code"] == "telegram_link_conflict"
    assert (
        await auth.client.delete(STATUS, headers=headers(winner))
    ).status_code == 204
    await auth.db.rollback()
    link = await auth.db.get(TelegramLink, user_id(winner))
    assert link is not None
    assert link.mini_app_linked
    assert link.bot_chat_id is None
    actions = await auth.db.scalars(
        select(AuditRecord.action).where(
            AuditRecord.action.like("identity.telegram_bot.%")
        )
    )
    assert set(actions) == {
        "identity.telegram_bot.link",
        "identity.telegram_bot.unlink",
    }


async def test_delivery_retry_replay_settings_and_revocation(
    auth: Auth, owner: Account, borrower: Account, bot: FakeBotApi, engine: AsyncEngine
) -> None:
    await set_consent(auth, owner, True)
    code = await claim(auth, bot, await issue(owner))
    assert (await mutate(owner, "/confirm", {"code": code})).status_code == 204
    bot.calls.clear()
    bot.failures.append(502)
    await enqueue(auth, owner, "Update for Telegram")
    await drain(engine, auth)
    await auth.db.rollback()
    job = await auth.db.scalar(
        select(OutboxMessage).where(OutboxMessage.topic == TOPIC)
    )
    assert job is not None
    assert job.attempts == 1
    assert job.processed_at is None

    with time_machine.travel(job.available_at + timedelta(seconds=1)):
        await process_outbox(create_session_factory(engine), auth.settings)
    item = await published(auth, owner)
    assert item.telegram_delivered
    assert len(bot.calls) == 2
    assert bot.calls[-1] == {
        "chat_id": 101,
        "text": "Update for Telegram",
        "reply_markup": {
            "inline_keyboard": [
                [
                    {
                        "text": "Open",
                        "url": f"https://campus.example/notifications?open={item.id}",
                    }
                ]
            ]
        },
    }
    link_path = f"/api/v1/notifications/items/{item.id}"
    assert (await auth.client.get(link_path, headers=owner.headers)).status_code == 200
    assert (
        await auth.client.get(link_path, headers=borrower.headers)
    ).status_code == 404

    async with create_session_factory(engine)() as session, session.begin():
        await outbox_handlers.get(TOPIC)(
            session, JobInfo(uuid4(), TOPIC, {"notification_id": str(item.id)}, 1)
        )
    assert len(bot.calls) == 2

    settings_path = "/api/v1/notifications/settings"
    patched = await auth.client.patch(
        settings_path, headers=headers(owner), json={"types": {"status.changed": False}}
    )
    assert patched.status_code == 200
    await enqueue(auth, owner, "Muted type")
    await drain(engine, auth)
    assert len(bot.calls) == 2

    patched = await auth.client.patch(
        settings_path, headers=headers(owner), json={"types": {"status.changed": True}}
    )
    assert patched.status_code == 200
    await set_consent(auth, owner, False)
    await enqueue(auth, owner, "Revoked transfer")
    await drain(engine, auth)
    assert len(bot.calls) == 2
    assert not (await auth.client.get(STATUS, headers=owner.headers)).json()[
        "consent_allowed"
    ]

    await set_consent(auth, owner, True)
    bot.failures.append(403)
    await enqueue(auth, owner, "Blocked bot")
    await drain(engine, auth)
    assert len(bot.calls) == 3
    assert not (await auth.client.get(STATUS, headers=owner.headers)).json()["linked"]


def test_mini_app_url(bot: FakeBotApi, auth: Auth) -> None:
    del bot
    settings: Settings = auth.app.state.settings
    notification_id = uuid4()
    main_app = settings.model_copy(update={"telegram_main_mini_app": True})
    assert delivery.notification_url(main_app, notification_id) == (
        f"https://t.me/campus_fixture_bot?startapp=n_{notification_id}"
    )
    named_app = settings.model_copy(update={"telegram_app_name": "campus"})
    assert delivery.notification_url(named_app, notification_id) == (
        f"https://t.me/campus_fixture_bot/campus?startapp=n_{notification_id}"
    )
