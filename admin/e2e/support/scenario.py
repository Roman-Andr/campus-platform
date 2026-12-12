"""Create per-test fixtures and read the delivery outbox on the CI stand."""

import asyncio
import json
import re
import secrets
import sys
from datetime import timedelta
from uuid import UUID, uuid4

import pyotp
from sqlalchemy import select, update

from campus.core import clock
from campus.core.config import encryption_key, get_settings
from campus.core.db import create_engine, create_session_factory
from campus.core.mail import MAIL_TOPIC
from campus.core.outbox import OutboxMessage
from campus.core.sealing import Keyring
from campus.modules import identity, university
from campus.modules.chat.service import create_personal_chat, post_message
from campus.modules.identity.consents import ConsentDecision, current_documents
from campus.modules.identity.models import RecoveryCode, SecondFactor, Session
from campus.modules.identity.second_factor import (
    RECOVERY_ALPHABET,
    RECOVERY_LENGTH,
    _associated_data,
    _recovery_hash,
)
from campus.modules.listings.models import Item, Listing
from campus.modules.moderation import ComplaintReason
from campus.modules.notifications.models import Inbox, Notification

SETTINGS = get_settings()


async def seed(db, roles):
    city = await db.scalar(select(university.City).filter_by(code="moscow"))
    dorm = await db.scalar(
        select(university.Dormitory).filter_by(city_id=city.id, code="dubki")
    )
    faculty = await db.scalar(
        select(university.Faculty).filter_by(city_id=city.id, code="cs")
    )
    documents = await current_documents(db)
    rules = next(doc for doc in documents if doc.kind == identity.DocumentKind.RULES)
    reason = ComplaintReason(
        id=uuid4(),
        code=f"e2e_{uuid4().hex}",
        name_ru="Нарушение правил",
        name_en="Rules violation",
        rules_document_id=rules.id,
        rules_clause="2.1",
        active=True,
    )
    db.add(reason)
    now = clock.now()
    accounts = []
    keyring = Keyring(
        [encryption_key(key) for key in SETTINGS.second_factor_encryption_keys]
    )
    for role in roles:
        user_id = uuid4()
        email = f"e2e-{user_id.hex}@edu.hse.ru"
        db.add(
            identity.User(
                id=user_id,
                email=email,
                first_name="Campus",
                last_name="Tester",
                account_type="student",
                city_id=city.id,
                faculty_id=faculty.id,
                dormitory_id=dorm.id,
                course=2,
            )
        )
        await db.flush()
        db.add(
            identity.UserEmail(
                user_id=user_id, email=email, kind="corporate", verified_at=now
            )
        )
        db.add(
            identity.Affiliation(
                user_id=user_id,
                kind=identity.AreaKind.DORMITORY,
                dormitory_id=dorm.id,
                state=identity.AffiliationState.CONFIRMED,
                channel=identity.ConfirmationChannel.LIST,
                confirmed_at=now,
                expires_at=now + SETTINGS.panel_session_ttl,
            )
        )
        for document in documents:
            if document.required:
                db.add(
                    ConsentDecision(
                        user_id=user_id,
                        document_id=document.id,
                        accepted=True,
                        decided_at=now,
                        session_id=uuid4(),
                    )
                )
        account = {"id": str(user_id), "email": email}
        if role != "student":
            db.add(identity.RoleAssignment(user_id=user_id, role=identity.Role(role)))
            secret = pyotp.random_base32()
            code = "".join(
                secrets.choice(RECOVERY_ALPHABET) for _ in range(RECOVERY_LENGTH)
            )
            db.add(
                SecondFactor(
                    user_id=user_id,
                    confirmed_at=now,
                    secret_sealed=keyring.seal(
                        secret.encode(), _associated_data(user_id)
                    ),
                )
            )
            db.add(
                RecoveryCode(
                    user_id=user_id, code_hash=_recovery_hash(SETTINGS, user_id, code)
                )
            )
            account["recovery"] = code
        accounts.append(account)
    return {"accounts": accounts, "dormitory": str(dorm.id), "reason": str(reason.id)}


async def seed_web(db):
    fixture = await seed(db, ["student", "student"])
    viewer_id, author_id = (UUID(account["id"]) for account in fixture["accounts"])
    author = await db.get(identity.User, author_id)
    title = f"Campus notebook {author_id.hex[:8]}"
    message = f"Hello from Campus {author_id.hex[:8]}"
    listing = Listing(
        author_id=author_id,
        city_id=author.city_id,
        kind="giveaway",
        title=title,
        description="A notebook for the next semester.",
        visibility="city",
        expires_at=clock.now() + SETTINGS.listing_lifetime,
        item=Item(mode="giveaway"),
    )
    starts = clock.now() + timedelta(days=1)
    event = Listing(
        author_id=author_id,
        city_id=author.city_id,
        kind="event",
        title=f"Campus concert {author_id.hex[:8]}",
        description="Music at the student centre.",
        visibility="city",
        event_starts_at=starts,
        event_ends_at=starts + timedelta(hours=1),
        event_location="Student centre",
        event_capacity=30,
        event_attendance_mode="self",
    )
    db.add_all([listing, event])
    await db.flush()
    chat, _ = await create_personal_chat(
        db, creator_id=viewer_id, recipient_id=author_id
    )
    await post_message(
        db,
        chat_id=chat.id,
        sender_id=author_id,
        client_id=uuid4(),
        text=message,
        settings=SETTINGS,
    )
    notification_id = uuid4()
    db.add(Inbox(user_id=viewer_id, sequence=1, read_sequence=0))
    db.add(
        Notification(
            id=notification_id,
            event_id=uuid4(),
            recipient_id=viewer_id,
            sequence=1,
            type="message.received",
            object_id=chat.id,
            occurred_at=clock.now(),
            text={"en": "New chat message", "ru": "Новое сообщение в чате"},
            params={"chat_id": str(chat.id)},
        )
    )
    return {
        "notification": {"id": str(notification_id), "sequence": 1},
        "email": fixture["accounts"][0]["email"],
        "listing": title,
        "listing_id": str(listing.id),
        "event_id": str(event.id),
        "event_title": event.title,
        "chat": str(chat.id),
        "message": message,
    }


async def mail_code(db, email):
    # The real API commits this mail atomically with issuing its one-time code.
    # Read the delivery boundary directly so CI needs no SMTP worker.
    message = await db.scalar(
        select(OutboxMessage.payload["text"].as_string())
        .where(
            OutboxMessage.topic == MAIL_TOPIC,
            OutboxMessage.payload["to"].as_string() == email,
        )
        .order_by(OutboxMessage.created_at.desc(), OutboxMessage.id.desc())
        .limit(1)
    )
    match = re.search(r"\b[0-9]{6}\b", message or "")
    if match is None:
        raise RuntimeError("Sign-in mail was not queued")
    return match.group()


async def next_factor(db, user_id):
    factor = await db.scalar(select(SecondFactor).filter_by(user_id=UUID(user_id)))
    keyring = Keyring(
        [encryption_key(key) for key in SETTINGS.second_factor_encryption_keys]
    )
    secret = keyring.open(
        factor.secret_sealed, _associated_data(factor.user_id)
    ).decode()
    totp = pyotp.TOTP(secret)
    step = totp.timecode(clock.now())
    valid = {totp.generate_otp(value) for value in range(step - 1, step + 2)}
    wrong = next(f"{value:06d}" for value in range(4) if f"{value:06d}" not in valid)
    return {"totp": totp.generate_otp(step), "wrong": wrong}


async def expire(db, user_id):
    result = await db.execute(
        update(Session)
        .where(
            Session.user_id == UUID(user_id),
            Session.platform == "admin",
            Session.revoked_at.is_(None),
        )
        .values(created_at=clock.now() - SETTINGS.panel_session_ttl)
        .returning(Session.id)
    )
    if result.scalar_one_or_none() is None:
        raise RuntimeError("Missing active panel session")


async def main(command, args):
    engine = create_engine(SETTINGS, pooled=False)
    try:
        async with create_session_factory(engine)() as db, db.begin():
            match command:
                case "seed":
                    output = await seed(db, args)
                case "seed-web":
                    output = await seed_web(db)
                case "mail":
                    output = await mail_code(db, *args)
                case "factor":
                    output = await next_factor(db, *args)
                case "expire":
                    output = await expire(db, *args)
                case _:
                    raise ValueError("Unknown fixture command")
        print(json.dumps(output))
    finally:
        await engine.dispose()


if __name__ == "__main__":
    asyncio.run(main(sys.argv[1], sys.argv[2:]))
