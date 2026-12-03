"""Authenticate every Centrifugo connection against its live device session."""

from typing import Any

import jwt
from fastapi import APIRouter, Request
from pydantic import BaseModel

from campus.core.web.auth import Principal
from campus.modules.identity import active_block, live_session, lock_account_access
from campus.modules.realtime.tokens import (
    RealtimeSecretMissingError,
    read_connection_token,
)

router = APIRouter(include_in_schema=False)
DENIED = {"error": {"code": 103, "message": "permission denied"}}


class ConnectData(BaseModel):
    token: str


class ConnectRequest(BaseModel):
    data: ConnectData | None = None


@router.post("/_internal/realtime/connect")
async def check_connection(request: Request, data: ConnectRequest) -> dict[str, Any]:
    factory = request.app.state.session_factory
    if factory is None or data.data is None:
        return DENIED
    try:
        user_id, session_id, expires_at = read_connection_token(
            request.app.state.settings, data.data.token
        )
    except jwt.InvalidTokenError, ValueError, RealtimeSecretMissingError:
        return DENIED
    async with factory() as session:
        await lock_account_access(session, user_id)
        if (
            not await live_session(session, Principal(user_id, session_id))
            or await active_block(session, user_id) is not None
        ):
            return DENIED
    # Centrifugo closes the expired socket. The client reconnects through this
    # proxy, so every renewal checks the device session and block again.
    return {"result": {"user": str(user_id), "expire_at": expires_at}}
