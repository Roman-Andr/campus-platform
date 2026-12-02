"""Web panel sessions: short lifetime and the passed second factor.

A web panel session is a device session signed in with the ``admin``
client platform (specification, 5.5.4; Appendix 4). It ends
``CAMPUS_PANEL_SESSION_TTL`` after its sign-in whatever the activity, and
``CAMPUS_PANEL_SESSION_IDLE_TIMEOUT`` after its last request; the last
activity is ``Session.updated_at``, moved by every panel request and token
refresh. An ended session is revoked in its own transaction, so the
revocation survives the error response.

Every ``/admin/...`` route requires such a session that passed the second
factor (:func:`require_panel_session`); the role check of the panel router
runs before it.
"""

from datetime import datetime
from typing import Annotated
from uuid import UUID

from fastapi import Depends, Request
from sqlalchemy import select

from campus.core import clock
from campus.core.config import ClientPlatform, Settings
from campus.core.i18n import N_
from campus.core.web import CurrentUser, DbSession, ProblemError, ProblemType
from campus.core.web.auth import UNAUTHORIZED
from campus.modules.identity.models import Session
from campus.modules.identity.sessions import revoke_sessions

PANEL_SESSION_REQUIRED = ProblemType(
    "panel_session_required",
    403,
    N_("Web panel session required"),
    N_("Sign in to the web panel to continue."),
)
SECOND_FACTOR_REQUIRED = ProblemType(
    "second_factor_required",
    403,
    N_("Second factor required"),
    N_("Enter the code of your authenticator app to open the web panel."),
)
PANEL_SESSION_EXPIRED = ProblemType(
    "panel_session_expired",
    401,
    N_("Web panel session expired"),
    N_("The web panel session has ended; sign in again."),
)


def panel_session_expired(device: Session, settings: Settings, now: datetime) -> bool:
    """Whether a web panel session reached its lifetime or idle limit."""
    return (
        now >= device.created_at + settings.panel_session_ttl
        or now >= device.updated_at + settings.panel_session_idle_timeout
    )


async def end_panel_session(request: Request, session_id: UUID) -> None:
    """Revoke an ended session in a transaction of its own."""
    async with request.app.state.session_factory() as session, session.begin():
        device = await session.scalar(
            select(Session).where(Session.id == session_id).with_for_update()
        )
        if device is not None:
            await revoke_sessions(request, session, [device])


async def panel_session(
    request: Request, session: DbSession, principal: CurrentUser
) -> Session:
    """The current web panel session, alive; records the activity."""
    device = await session.get(Session, principal.session_id)
    if device is None or device.revoked_at is not None:
        raise ProblemError(UNAUTHORIZED, headers={"WWW-Authenticate": "Bearer"})
    if device.platform != ClientPlatform.ADMIN:
        raise ProblemError(PANEL_SESSION_REQUIRED)
    settings: Settings = request.app.state.settings
    now = clock.now()
    if panel_session_expired(device, settings, now):
        await end_panel_session(request, device.id)
        raise ProblemError(
            PANEL_SESSION_EXPIRED, headers={"WWW-Authenticate": "Bearer"}
        )
    device.updated_at = now
    # Take the session row first: the lock order is session, second factor.
    await session.flush()
    return device


PanelSession = Annotated[Session, Depends(panel_session)]


async def require_panel_session(device: PanelSession) -> None:
    """A FastAPI dependency of the panel router: second factor passed."""
    if device.second_factor_at is None:
        raise ProblemError(SECOND_FACTOR_REQUIRED)
