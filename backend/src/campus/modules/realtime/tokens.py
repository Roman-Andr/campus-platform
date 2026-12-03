"""Centrifugo connection and subscription JWT tokens.

The connect proxy verifies a short-lived, device-bound credential. Centrifugo
independently verifies subscription JWTs, which bind the user to one channel.
"""

from datetime import datetime
from uuid import UUID, uuid4

import jwt

from campus.core import clock
from campus.core.config import Settings
from campus.modules.realtime.channels import Channel

CONNECT_PURPOSE = "campus-realtime-connect"


class RealtimeSecretMissingError(RuntimeError):
    """CAMPUS_CENTRIFUGO_TOKEN_HMAC_SECRET is required to issue tokens."""

    def __init__(self) -> None:
        super().__init__("CAMPUS_CENTRIFUGO_TOKEN_HMAC_SECRET is required")


def _secret(settings: Settings) -> str:
    if settings.centrifugo_token_hmac_secret is None:
        raise RealtimeSecretMissingError
    return settings.centrifugo_token_hmac_secret.get_secret_value()


def _encode(settings: Settings, claims: dict[str, object]) -> str:
    return jwt.encode(claims, _secret(settings), algorithm="HS256")


def connection_token(
    settings: Settings, user_id: UUID, session_id: UUID
) -> tuple[str, datetime]:
    """A connection token of the user's device session and its expiry."""
    issued_at = clock.now()
    expires_at = issued_at + settings.centrifugo_connection_token_ttl
    token = _encode(
        settings,
        {
            "sub": str(user_id),
            "sid": str(session_id),
            "purpose": CONNECT_PURPOSE,
            "iat": int(issued_at.timestamp()),
            "exp": int(expires_at.timestamp()),
            "jti": str(uuid4()),
        },
    )
    return token, expires_at


def subscription_token(
    settings: Settings, user_id: UUID, session_id: UUID, channel: Channel
) -> tuple[str, datetime]:
    """A token to subscribe to exactly ``channel`` and its expiry."""
    issued_at = clock.now()
    expires_at = issued_at + settings.centrifugo_subscription_token_ttl
    token = _encode(
        settings,
        {
            "sub": str(user_id),
            "sid": str(session_id),
            "channel": channel.name,
            "iat": int(issued_at.timestamp()),
            "exp": int(expires_at.timestamp()),
            "jti": str(uuid4()),
        },
    )
    return token, expires_at


def read_connection_token(settings: Settings, token: str) -> tuple[UUID, UUID, int]:
    claims = jwt.decode(
        token,
        _secret(settings),
        algorithms=["HS256"],
        options={
            "require": ["sub", "sid", "exp", "purpose"],
            "verify_exp": False,
            "verify_iat": False,
        },
    )
    if claims["purpose"] != CONNECT_PURPOSE:
        raise jwt.InvalidTokenError
    expires_at = claims["exp"]
    if not isinstance(expires_at, int) or expires_at <= clock.now().timestamp():
        raise jwt.ExpiredSignatureError
    return UUID(claims["sub"]), UUID(claims["sid"]), expires_at
