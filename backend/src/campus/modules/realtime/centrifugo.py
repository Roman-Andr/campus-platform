"""Centrifugo server API client used by the API and the worker."""

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from uuid import UUID

from cent import ApiError, AsyncClient, CentError

from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.web import ProblemError, ProblemType


class CentrifugoNotConfiguredError(RuntimeError):
    """The server API endpoint or key is not set."""

    def __init__(self) -> None:
        super().__init__(
            "CAMPUS_CENTRIFUGO_API_URL and CAMPUS_CENTRIFUGO_API_KEY are required"
        )


@asynccontextmanager
async def centrifugo_client(settings: Settings) -> AsyncIterator[AsyncClient]:
    """A server API client of Centrifugo over HTTP.

    The server API is reachable only by the server processes; clients use the
    public transports only. The client is closed with the context.
    """
    if settings.centrifugo_api_url is None or settings.centrifugo_api_key is None:
        raise CentrifugoNotConfiguredError
    async with AsyncClient(
        api_endpoint=settings.centrifugo_api_url,
        api_key=settings.centrifugo_api_key.get_secret_value(),
        request_timeout=settings.centrifugo_api_timeout,
    ) as client:
        yield client


DISCONNECT_UNAVAILABLE = ProblemType(
    "realtime_disconnect_unavailable", 503, N_("Could not revoke realtime access.")
)


async def disconnect_user(settings: Settings, user_id: UUID) -> None:
    """Close current connections before the moderation transaction commits."""
    if (
        settings.centrifugo_api_url is None
        and settings.centrifugo_token_hmac_secret is None
    ):
        return
    try:
        async with centrifugo_client(settings) as client:
            await client.disconnect(user=str(user_id))
    except (ApiError, CentError, CentrifugoNotConfiguredError) as error:
        raise ProblemError(DISCONNECT_UNAVAILABLE) from error
