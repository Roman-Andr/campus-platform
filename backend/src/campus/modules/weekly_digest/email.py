"""Localized digest email with a signed recipient-specific unsubscribe URL."""

import hmac
from email.message import EmailMessage
from html import escape
from uuid import UUID

from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Locale, Settings, get_settings
from campus.core.i18n import N_, translate
from campus.core.jobs import JobInfo
from campus.core.mail import build_message, send_message
from campus.core.outbox import outbox_handlers
from campus.core.web.auth import digest as sign
from campus.modules.notifications import effective_settings, lock_notification_settings
from campus.modules.weekly_digest.content import DigestContent, digest_content
from campus.modules.weekly_digest.models import WeeklyDigest
from campus.modules.weekly_digest.schedule import EMAIL_TOPIC, eligible_recipient

SUBJECT = N_("Weekly campus digest")
EVENTS = N_("Upcoming events")
PURCHASES = N_("Open group purchases")
TOPICS = N_("Popular dormitory discussions")
OPEN_DIGEST = N_("Open the digest in Campus")
UNSUBSCRIBE = N_("Unsubscribe from digest emails")
UNSUBSCRIBED = N_("You have unsubscribed from weekly digest emails.")
UNSUBSCRIBE_PATH = "/digest/unsubscribe"
ONE_CLICK = "List-Unsubscribe=One-Click"


def signature(settings: Settings, digest_id: UUID) -> str:
    return sign(settings, f"weekly-digest:unsubscribe:{digest_id}")


def valid_signature(settings: Settings, digest_id: UUID, token: str) -> bool:
    return token.isascii() and hmac.compare_digest(
        signature(settings, digest_id), token
    )


def unsubscribe_path(digest_id: UUID, token: str) -> str:
    return f"/api/v1{UNSUBSCRIBE_PATH}/{digest_id}/{token}"


def digest_email(  # noqa: PLR0913 - envelope and localized content
    settings: Settings,
    job: JobInfo,
    digest_id: UUID,
    *,
    recipient: str,
    locale: Locale,
    content: DigestContent,
) -> EmailMessage:
    origin = str(settings.weekly_digest_web_url).rstrip("/")
    app = f"{origin}/#"
    unsubscribe = origin + unsubscribe_path(digest_id, signature(settings, digest_id))
    subject = translate(SUBJECT, locale)
    text_parts = [subject]
    html_parts = [f'<html lang="{locale}"><body><h1>{escape(subject)}</h1>']
    for heading, entries, route in (
        (EVENTS, content.events, "/listings"),
        (PURCHASES, content.purchases, "/listings"),
        (TOPICS, content.topics, "/forum/topics"),
    ):
        if not entries:
            continue
        label = translate(heading, locale)
        text_parts.extend(("", label))
        html_parts.append(f"<h2>{escape(label)}</h2><ul>")
        for entry in entries:
            link = f"{app}{route}/{entry.id}"
            text_parts.append(f"- {entry.title}: {link}")
            html_parts.append(
                f'<li><a href="{escape(link)}">{escape(entry.title)}</a></li>'
            )
        html_parts.append("</ul>")
    for label_id, link in (
        (OPEN_DIGEST, f"{app}/digest/{digest_id}"),
        (UNSUBSCRIBE, unsubscribe),
    ):
        label = translate(label_id, locale)
        text_parts.extend(("", f"{label}: {link}"))
        html_parts.append(f'<p><a href="{escape(link)}">{escape(label)}</a></p>')
    html_parts.append("</body></html>")
    message = build_message(
        settings,
        JobInfo(
            job.id,
            job.topic,
            {
                "to": recipient,
                "subject": subject,
                "text": "\n".join(text_parts),
                "html": "".join(html_parts),
            },
            job.attempt,
        ),
    )
    message["List-Unsubscribe"] = f"<{unsubscribe}>"
    message["List-Unsubscribe-Post"] = ONE_CLICK
    return message


@outbox_handlers.register(EMAIL_TOPIC)
async def send_digest_email(session: AsyncSession, job: JobInfo) -> None:
    settings = get_settings()
    if settings.weekly_digest_web_url is None:
        return
    row = await session.get(WeeklyDigest, UUID(job.payload["digest_id"]))
    if row is None or not row.email_queued:
        return
    user = await eligible_recipient(session, row.user_id)
    if user is None:
        return
    await lock_notification_settings(session, user.id)
    prefs = await effective_settings(session, user.id, settings)
    if not prefs.digest_email:
        return
    content = await digest_content(session, user, settings, clock.now(), row)
    if content.has_items:
        message = digest_email(
            settings,
            job,
            row.id,
            recipient=user.email,
            locale=prefs.digest_email_locale,
            content=content,
        )
        await send_message(settings, message)
