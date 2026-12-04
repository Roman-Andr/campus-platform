"""Owner access to a digest and the public email unsubscribe endpoints."""

from html import escape
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Form, Request, Response
from fastapi.responses import HTMLResponse
from sqlalchemy import select

from campus.core import clock
from campus.core.config import Settings
from campus.core.i18n import translate
from campus.core.web import ApiRoute, CurrentUser, DbSession, ProblemError, api_router
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import User
from campus.modules.notifications import (
    editable_settings,
    effective_settings,
    user_timezone,
)
from campus.modules.weekly_digest.content import DigestOutput, digest_content
from campus.modules.weekly_digest.email import (
    UNSUBSCRIBE,
    UNSUBSCRIBE_PATH,
    UNSUBSCRIBED,
    unsubscribe_path,
    valid_signature,
)
from campus.modules.weekly_digest.models import WeeklyDigest

router = api_router(tags=["Weekly digest"])
PRIVATE_HEADERS = {
    "Cache-Control": "private, no-store",
    "Referrer-Policy": "no-referrer",
    "Content-Security-Policy": (
        "default-src 'none'; form-action 'self'; frame-ancestors 'none'"
    ),
}


class UnsubscribeRoute(ApiRoute):
    """The signed URL authorizes a naturally idempotent RFC 8058 request."""

    requires_client_headers = False
    requires_idempotency_key = False


unsubscribe_router = APIRouter(route_class=UnsubscribeRoute, include_in_schema=False)


@router.get("/digest/{digest_id}")
async def get_weekly_digest(
    digest_id: UUID,
    session: DbSession,
    principal: CurrentUser,
    request: Request,
    response: Response,
) -> DigestOutput:
    row = await session.scalar(
        select(WeeklyDigest).where(
            WeeklyDigest.id == digest_id, WeeklyDigest.user_id == principal.user_id
        )
    )
    if row is None:
        raise ProblemError(NOT_FOUND)
    settings: Settings = request.app.state.settings
    user = await session.get_one(User, principal.user_id)
    content = await digest_content(session, user, settings, clock.now(), row)
    response.headers["Cache-Control"] = "private, no-store"
    timezone = await user_timezone(session, principal.user_id, settings)
    return DigestOutput(
        week_start=row.week_start,
        timezone=timezone,
        events=content.events,
        purchases=content.purchases,
        topics=content.topics,
    )


async def unsubscribe_recipient(
    session: DbSession, settings: Settings, digest_id: UUID, token: str
) -> UUID:
    if not valid_signature(settings, digest_id, token):
        raise ProblemError(NOT_FOUND)
    row = await session.get(WeeklyDigest, digest_id)
    if row is None or not row.email_queued:
        raise ProblemError(NOT_FOUND)
    return row.user_id


@unsubscribe_router.get(UNSUBSCRIBE_PATH + "/{digest_id}/{token}")
async def confirm_digest_unsubscribe(
    digest_id: UUID, token: str, request: Request, session: DbSession
) -> HTMLResponse:
    settings: Settings = request.app.state.settings
    user_id = await unsubscribe_recipient(session, settings, digest_id, token)
    prefs = await effective_settings(session, user_id, settings)
    action = escape(unsubscribe_path(digest_id, token))
    label = escape(translate(UNSUBSCRIBE, prefs.digest_email_locale))
    return HTMLResponse(
        f'<!doctype html><html lang="{prefs.digest_email_locale}">'
        f'<meta charset="utf-8"><title>{label}</title>'
        f'<form method="post" action="{action}"><h1>{label}</h1>'
        f'<button name="List-Unsubscribe" value="One-Click">{label}</button>'
        "</form></html>",
        headers=PRIVATE_HEADERS,
    )


@unsubscribe_router.post(UNSUBSCRIBE_PATH + "/{digest_id}/{token}")
async def unsubscribe_from_weekly_digest(
    digest_id: UUID,
    token: str,
    request: Request,
    session: DbSession,
    action: Annotated[str, Form(alias="List-Unsubscribe", pattern=r"^One-Click$")],  # noqa: ARG001 - form validation
) -> Response:
    settings: Settings = request.app.state.settings
    user_id = await unsubscribe_recipient(session, settings, digest_id, token)
    row, created = await editable_settings(session, user_id, settings)
    if row.digest_email:
        row.digest_email = False
        if not created:
            row.version += 1
    prefs = await effective_settings(session, user_id, settings)
    confirmation = escape(translate(UNSUBSCRIBED, prefs.digest_email_locale))
    return HTMLResponse(
        f'<!doctype html><html lang="{prefs.digest_email_locale}">'
        f'<meta charset="utf-8"><title>{confirmation}</title>'
        f"<p>{confirmation}</p></html>",
        headers=PRIVATE_HEADERS,
    )
