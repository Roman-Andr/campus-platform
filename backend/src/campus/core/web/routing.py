"""Route class of API endpoints: client checks, idempotency, transaction.

Routers of domain modules use :func:`api_router`. For every request of such
a route, before FastAPI validates parameters:

1. the client platform and version are checked
   (:mod:`campus.core.web.clients`);
2. a mutating request (POST, PUT, PATCH, DELETE) must carry a UUID
   ``Idempotency-Key``;
3. a database session is opened for the request (:data:`DbSession`); a
   mutating request claims its key in it (:mod:`campus.core.idempotency`);
   its response is stored encrypted with
   ``CAMPUS_IDEMPOTENCY_ENCRYPTION_KEYS`` (checked when the API starts).

The endpoint runs in that session's transaction and does not commit: a 2xx
response is committed together with the stored idempotent response; an
exception or any other status rolls everything back, including the key. An
endpoint may return an :class:`IdempotentProblemResponse` to commit a
deliberate 4xx with its side effect and store it for a retry.
The headers and error responses are added to the OpenAPI schema.
"""

import hashlib
from collections.abc import Callable, Coroutine, Sequence
from contextvars import ContextVar
from dataclasses import dataclass
from functools import wraps
from inspect import iscoroutinefunction
from typing import Annotated, Any
from uuid import UUID

from fastapi import APIRouter, Depends, Header, Request, Response
from fastapi.params import Depends as DependsParam
from fastapi.routing import APIRoute
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker
from starlette.concurrency import run_in_threadpool

from campus.core import clock
from campus.core.config import ClientPlatform, Settings, encryption_key
from campus.core.db import DatabaseNotConfiguredError
from campus.core.i18n import N_
from campus.core.idempotency import (
    ANONYMOUS_SCOPE,
    IdempotencyKeyReusedError,
    ResponseKeyring,
    StoredResponse,
    claim_idempotency_key,
    store_response,
)
from campus.core.web.auth import (
    MEMBER_ACTION,
    UNAUTHORIZED,
    Principal,
    authenticate,
    check_member_read,
)
from campus.core.web.clients import (
    PLATFORM_HEADER,
    VERSION_HEADER,
    check_client_version,
)
from campus.core.web.problems import (
    IdempotentProblemResponse,
    Problem,
    ProblemError,
    ProblemType,
)

MUTATING_METHODS = frozenset({"POST", "PUT", "PATCH", "DELETE"})
IDEMPOTENCY_KEY_HEADER = "Idempotency-Key"
REPLAYED_HEADER = "Idempotent-Replayed"

IDEMPOTENCY_KEY_MISSING = ProblemType(
    "idempotency_key_missing",
    400,
    N_("Idempotency key missing"),
    N_("Requests that change data need an Idempotency-Key header."),
)
IDEMPOTENCY_KEY_INVALID = ProblemType(
    "idempotency_key_invalid",
    400,
    N_("Invalid idempotency key"),
    N_("The Idempotency-Key header must be a UUID."),
)
IDEMPOTENCY_KEY_REUSED = ProblemType(
    "idempotency_key_reused",
    422,
    N_("Idempotency key reused"),
    N_("This Idempotency-Key was already used for a different request."),
)

# Stored with an idempotent response; others are set anew on every response.
_NOT_STORED_HEADERS = frozenset({b"content-length", b"x-request-id"})


async def _client_headers(
    platform: Annotated[
        ClientPlatform,
        Header(alias=PLATFORM_HEADER, description="Client application."),
    ],
    version: Annotated[
        str,
        Header(
            alias=VERSION_HEADER,
            description="Client version, e.g. 1.4.0.",
            examples=["1.0.0"],
        ),
    ],
) -> None:
    """Document the client headers; :class:`ApiRoute` checks them."""
    del platform, version


async def _idempotency_header(
    key: Annotated[
        UUID,
        Header(
            alias=IDEMPOTENCY_KEY_HEADER,
            description=(
                "Unique per operation; a repeat with the same key within 24"
                " hours returns the original response."
            ),
        ),
    ],
) -> None:
    """Document the Idempotency-Key header; :class:`ApiRoute` checks it."""
    del key


def _problem(description: str) -> dict[str, Any]:
    return {"model": Problem, "description": description}


_ERROR_RESPONSES: dict[int | str, dict[str, Any]] = {
    400: _problem(
        "Bad request: client headers or Idempotency-Key missing or invalid"
        " (client_version_missing, client_version_invalid,"
        " idempotency_key_missing, idempotency_key_invalid, ...)."
    ),
    403: _problem(
        "Current mandatory documents must be accepted (consent_required); "
        "errors list document kinds and version IDs."
    ),
    401: _problem("Invalid, expired or revoked authentication (unauthorized)."),
    422: _problem(
        "Invalid request (validation_failed) or Idempotency-Key used for a"
        " different request (idempotency_key_reused)."
    ),
    426: _problem("The client version is too old (client_update_required)."),
    500: _problem("Internal error (internal_error)."),
}


def _session_factory(request: Request) -> async_sessionmaker[AsyncSession] | None:
    factory: async_sessionmaker[AsyncSession] | None = getattr(
        request.app.state, "session_factory", None
    )
    return factory


def _request_session(request: Request) -> AsyncSession:
    session: AsyncSession | None = getattr(request.state, "db_session", None)
    if session is None:
        raise DatabaseNotConfiguredError
    return session


DbSession = Annotated[AsyncSession, Depends(_request_session)]
"""The session of the current request; endpoints flush but never commit."""


def response_keyring(settings: Settings) -> ResponseKeyring:
    """The keyring of stored responses; fails without configured keys."""
    return ResponseKeyring(
        [encryption_key(key) for key in settings.idempotency_encryption_keys]
    )


def _keyring(request: Request) -> ResponseKeyring:
    # Set when the API starts, so a missing key stops the start.
    keyring: ResponseKeyring = request.app.state.idempotency_keyring
    return keyring


def _idempotency_key(request: Request) -> UUID:
    value = request.headers.get(IDEMPOTENCY_KEY_HEADER)
    if not value:
        raise ProblemError(IDEMPOTENCY_KEY_MISSING)
    try:
        return UUID(value)
    except ValueError:
        raise ProblemError(IDEMPOTENCY_KEY_INVALID) from None


async def _fingerprint(request: Request) -> bytes:
    digest = hashlib.sha256()
    for part in (request.method, request.url.path, request.url.query):
        digest.update(part.encode())
        digest.update(b"\0")
    digest.update(await request.body())
    return digest.digest()


def _stored(response: Response) -> StoredResponse:
    return StoredResponse(
        status_code=response.status_code,
        body=bytes(response.body),
        headers=[
            (name.decode("latin-1"), value.decode("latin-1"))
            for name, value in response.raw_headers
            if name.lower() not in _NOT_STORED_HEADERS
        ],
    )


def _replay(stored: StoredResponse) -> Response:
    response = Response(content=stored.body, status_code=stored.status_code)
    for name, value in stored.headers:
        response.headers.append(name, value)
    response.headers[REPLAYED_HEADER] = "true"
    return response


member_action_actor: ContextVar[UUID | None] = ContextVar(
    "member_action_actor", default=None
)


_replayed_response: ContextVar[Response | None] = ContextVar(
    "replayed_response", default=None
)


def replayed_response() -> Response | None:
    """Expose the saved response to dependencies that guard its replay."""
    return _replayed_response.get()


def _with_replay(endpoint: Callable[..., Any]) -> Callable[..., Any]:
    @wraps(endpoint)
    async def invoke(*args: Any, **kwargs: Any) -> Any:
        # FastAPI has resolved dependencies (including current permissions)
        # before invoking this function. Replays skip only the endpoint.
        replay = replayed_response()
        if replay is not None:
            return replay
        if iscoroutinefunction(endpoint):
            return await endpoint(*args, **kwargs)
        return await run_in_threadpool(endpoint, *args, **kwargs)

    return invoke


@dataclass(frozen=True, slots=True)
class MemberActionDispatch:
    """A single internal domain call owned by an enclosing transaction."""

    method: str
    operation: str
    user_id: UUID
    session: AsyncSession
    key: UUID


async def check_account_gates(
    request: Request,
    session: AsyncSession,
    principal: Principal | None,
) -> None:
    if principal is None:
        return
    restrictions = getattr(request.app.state, "account_access_gate", None)
    if restrictions is not None and await restrictions(request, session, principal):
        return
    gate = getattr(request.app.state, "consent_gate", None)
    if gate is not None:
        await gate(request, session, principal)


async def _dispatch_member_action(
    request: Request,
    operation: str,
    principal: Principal | None,
    handler: Callable[[Request], Coroutine[Any, Any, Response]],
) -> Response | None:
    dispatch: MemberActionDispatch | None = request.scope.get(MEMBER_ACTION)
    if dispatch is None:
        return None
    if (
        dispatch.operation != operation
        or dispatch.method != request.method
        or principal is None
        or principal.user_id != dispatch.user_id
    ):
        raise ProblemError(UNAUTHORIZED)
    request.state.idempotency_key = dispatch.key
    request.state.db_session = dispatch.session
    await check_account_gates(request, dispatch.session, principal)
    # The enclosing assistant endpoint owns the transaction and the action log.
    token = member_action_actor.set(dispatch.user_id)
    try:
        return await handler(request)
    finally:
        member_action_actor.reset(token)


class ApiRoute(APIRoute):
    """API endpoint: client checks, idempotency and the request transaction."""

    stores_mutation_response = True
    requires_idempotency_key = True
    requires_client_headers = True

    def __init__(
        self,
        path: str,
        endpoint: Callable[..., Any],
        *,
        methods: set[str] | list[str] | None = None,
        dependencies: Sequence[DependsParam] | None = None,
        responses: dict[int | str, dict[str, Any]] | None = None,
        **kwargs: Any,
    ) -> None:
        upper = {method.upper() for method in methods or ("GET",)}
        self.mutating = self.requires_idempotency_key and bool(upper & MUTATING_METHODS)
        own = [Depends(_client_headers)] if self.requires_client_headers else []
        if self.mutating:
            own.append(Depends(self.idempotency_header))
        errors = dict(_ERROR_RESPONSES)
        if not self.requires_client_headers:
            errors.pop(426)
        super().__init__(
            path,
            _with_replay(endpoint)
            if self.mutating and self.stores_mutation_response
            else endpoint,
            methods=methods,
            dependencies=[*own, *(dependencies or [])],
            responses={**errors, **(responses or {})},
            **kwargs,
        )

    idempotency_header = staticmethod(_idempotency_header)

    def check_client(self, request: Request, settings: Settings) -> None:
        if self.requires_client_headers:
            check_client_version(request, settings)

    def get_route_handler(self) -> Callable[[Request], Coroutine[Any, Any, Response]]:
        """Wrap FastAPI's handler with the checks and the transaction."""
        handler = super().get_route_handler()
        mutating = self.mutating
        stores_response = self.stores_mutation_response

        async def route_handler(request: Request) -> Response:
            settings: Settings = request.app.state.settings
            self.check_client(request, settings)
            # OpenAPI uses the handler name when no explicit ID is set.
            # Included routers can retain their own default unique ID.
            operation = self.operation_id or self.name
            check_member_read(request, operation)
            principal = await authenticate(request)
            if (
                response := await _dispatch_member_action(
                    request, operation, principal, handler
                )
            ) is not None:
                return response
            key = _idempotency_key(request) if mutating else None
            request.state.idempotency_key = key
            key = key if stores_response else None

            sessions = _session_factory(request)
            if sessions is None:
                if mutating:
                    raise DatabaseNotConfiguredError
                return await handler(request)

            async with sessions() as session:
                request.state.db_session = session
                await check_account_gates(request, session, principal)
                scope = str(principal.user_id) if principal else ANONYMOUS_SCOPE
                if key is not None:
                    keyring = _keyring(request)
                    try:
                        stored = await claim_idempotency_key(
                            session,
                            keyring=keyring,
                            scope=scope,
                            key=key,
                            fingerprint=await _fingerprint(request),
                            now=clock.now(),
                            ttl=settings.idempotency_key_ttl,
                        )
                    except IdempotencyKeyReusedError:
                        raise ProblemError(IDEMPOTENCY_KEY_REUSED) from None
                    if stored is not None:
                        token = _replayed_response.set(_replay(stored))
                        try:
                            return await handler(request)
                        finally:
                            _replayed_response.reset(token)
                            # Dependencies are read-only guards; never commit
                            # any incidental writes on a replay.
                            await session.rollback()

                response = await handler(request)
                if not 200 <= response.status_code < 300:  # noqa: PLR2004
                    if isinstance(response, IdempotentProblemResponse):
                        if key is not None:
                            await store_response(
                                session,
                                keyring=keyring,
                                scope=scope,
                                key=key,
                                response=_stored(response),
                            )
                        await session.commit()
                    else:
                        await session.rollback()
                    return response
                if key is not None:
                    await store_response(
                        session,
                        keyring=keyring,
                        scope=scope,
                        key=key,
                        response=_stored(response),
                    )
                await session.commit()
                return response

        return route_handler


def api_router(**kwargs: Any) -> APIRouter:
    """Router whose endpoints are :class:`ApiRoute` s."""
    return APIRouter(route_class=ApiRoute, **kwargs)
