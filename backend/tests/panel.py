"""Test shortcut to the web panel: a session that passed the second factor.

Every ``/admin/...`` route requires a web panel session (client platform
``admin``) that passed the TOTP second factor. Tests of panel features
are not about signing in, so they turn the account's device session into
such a session directly in the database; the real flow — enrollment,
codes, limits and session lifetime — is tested in
``tests/test_second_factor.py``.
"""

from typing import Any
from uuid import UUID

import jwt
from sqlalchemy import update
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import ClientPlatform
from campus.modules.identity import Session


def session_id(tokens: dict[str, Any]) -> UUID:
    """The device session of an access token."""
    claims = jwt.decode(tokens["access_token"], options={"verify_signature": False})
    return UUID(claims["sid"])


async def open_panel(db: AsyncSession, tokens: dict[str, Any]) -> None:
    """Make the session of ``tokens`` a panel session past the second factor."""
    await db.execute(
        update(Session)
        .where(Session.id == session_id(tokens))
        .values(platform=ClientPlatform.ADMIN, second_factor_at=clock.now())
    )
    await db.commit()
