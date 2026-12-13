"""FastAPI application factory."""

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from typing import Any

from asgi_correlation_id import CorrelationIdMiddleware
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.routing import APIRoute
from uvicorn.middleware.proxy_headers import ProxyHeadersMiddleware

from campus import __version__
from campus.api import admin, health
from campus.api.access_log import AccessLogMiddleware
from campus.core.config import Settings, get_settings
from campus.core.db import create_engine, create_session_factory
from campus.core.metrics import HttpMetricsMiddleware, Metrics, metrics_server
from campus.core.observability import configure_observability
from campus.core.web import (
    install_problem_handlers,
    response_keyring,
    use_problem_media_type,
)
from campus.modules import (
    ai,
    booking,
    chat,
    data_exports,
    files,
    identity,
    listings,
    moderation,
    notifications,
    points,
    profiles,
    realtime,
    reputation,
    university,
    weekly_digest,
)
from campus.modules.account_deletion import router as account_deletion_router
from campus.modules.campus_search import router as campus_search_router
from campus.modules.communities import router as communities_router
from campus.modules.forum import router as forum_router
from campus.modules.reference import router as reference_router
from campus.modules.subscription_feed.api import router as subscription_feed_router

API_PREFIX = "/api/v1"


def _operation_id(route: APIRoute) -> str:
    # Stable, readable operation IDs for generated clients: the handler name.
    return route.name


def _install_openapi(app: FastAPI) -> None:
    """Post-process the generated schema (error media type, problem codes)."""
    generate = app.openapi

    def openapi() -> dict[str, Any]:
        if app.openapi_schema is None:
            app.openapi_schema = use_problem_media_type(generate())
        return app.openapi_schema

    app.openapi = openapi  # type: ignore[method-assign]


def create_app(settings: Settings | None = None) -> FastAPI:  # noqa: PLR0915
    """Build the API application; used by uvicorn as a factory."""
    settings = settings or get_settings()
    configure_observability(settings, process="api")
    metrics = Metrics(settings, "api")
    engine = create_engine(settings) if settings.database_url else None

    @asynccontextmanager
    async def lifespan(_app: FastAPI) -> AsyncIterator[None]:
        # Fail fast: without keys no request that changes data could run.
        _app.state.idempotency_keyring = response_keyring(settings)
        async with metrics_server(metrics):
            yield
        redis = getattr(_app.state, "auth_redis", None)
        if redis is not None:
            await redis.aclose()
        storage = getattr(_app.state, "auth_limit_storage", None)
        if storage is not None:
            storage.bridge.storage.connection_pool.disconnect()
        if engine is not None:
            await engine.dispose()

    app = FastAPI(
        title="Campus API",
        version=__version__,
        openapi_url=f"{API_PREFIX}/openapi.json",
        docs_url=f"{API_PREFIX}/docs",
        redoc_url=f"{API_PREFIX}/redoc",
        generate_unique_id_function=_operation_id,
        lifespan=lifespan,
    )
    app.state.consent_gate = identity.check_consents
    app.state.account_access_gate = identity.check_account_access
    app.state.metrics = metrics
    app.state.settings = settings
    app.state.session_factory = (
        create_session_factory(engine) if engine is not None else None
    )
    install_problem_handlers(app)
    _install_openapi(app)
    app.include_router(admin.router, prefix=API_PREFIX)
    app.include_router(health.router, prefix=API_PREFIX)
    app.include_router(university.router, prefix=API_PREFIX)
    app.include_router(identity.router, prefix=API_PREFIX)
    app.include_router(points.router, prefix=API_PREFIX)
    app.include_router(account_deletion_router, prefix=API_PREFIX)
    app.include_router(data_exports.router, prefix=API_PREFIX)
    app.include_router(identity.second_factor_router, prefix=API_PREFIX)
    app.include_router(identity.consent_router, prefix=API_PREFIX)
    app.include_router(ai.router, prefix=API_PREFIX)
    app.include_router(booking.router, prefix=API_PREFIX)
    app.include_router(identity.profile_router, prefix=API_PREFIX)
    app.include_router(identity.telegram_bot_router, prefix=API_PREFIX)
    app.include_router(identity.telegram_webhook_router, prefix=API_PREFIX)
    app.include_router(identity.privacy_router, prefix=API_PREFIX)
    app.include_router(identity.skills_router, prefix=API_PREFIX)
    app.include_router(moderation.appeals_router, prefix=API_PREFIX)
    app.include_router(moderation.router, prefix=API_PREFIX)
    app.include_router(moderation.sanctions_router, prefix=API_PREFIX)
    app.include_router(moderation.disputes_router, prefix=API_PREFIX)
    app.include_router(moderation.complaints_router, prefix=API_PREFIX)
    app.include_router(identity.sessions_router, prefix=API_PREFIX)
    app.include_router(identity.email_router, prefix=API_PREFIX)
    app.include_router(listings.router, prefix=API_PREFIX)
    app.include_router(communities_router, prefix=API_PREFIX)
    app.include_router(forum_router, prefix=API_PREFIX)
    app.include_router(campus_search_router, prefix=API_PREFIX)
    app.include_router(subscription_feed_router, prefix=API_PREFIX)
    app.include_router(reference_router, prefix=API_PREFIX)
    app.include_router(listings.calendar_router, prefix=API_PREFIX)
    app.include_router(listings.saved_search_router, prefix=API_PREFIX)
    app.include_router(listings.subscription_router, prefix=API_PREFIX)
    app.include_router(files.router, prefix=API_PREFIX)
    app.include_router(files.profile_router, prefix=API_PREFIX)
    app.include_router(realtime.router, prefix=API_PREFIX)
    app.include_router(realtime.connect_proxy_router)
    app.include_router(notifications.router, prefix=API_PREFIX)
    app.include_router(weekly_digest.router, prefix=API_PREFIX)
    app.include_router(weekly_digest.unsubscribe_router, prefix=API_PREFIX)
    app.include_router(chat.router, prefix=API_PREFIX)
    app.include_router(reputation.device_router, prefix=API_PREFIX)
    app.include_router(reputation.qr_router, prefix=API_PREFIX)
    app.include_router(reputation.code_router, prefix=API_PREFIX)
    app.include_router(reputation.time_router, prefix=API_PREFIX)
    app.include_router(reputation.attendance_router, prefix=API_PREFIX)
    app.include_router(reputation.no_show_router, prefix=API_PREFIX)
    app.include_router(reputation.event_no_show_router, prefix=API_PREFIX)
    app.include_router(reputation.loan_router, prefix=API_PREFIX)
    app.include_router(reputation.review_router, prefix=API_PREFIX)
    app.include_router(reputation.reviews_router, prefix=API_PREFIX)
    app.include_router(reputation.reputation_router, prefix=API_PREFIX)
    app.include_router(profiles.affiliation_router, prefix=API_PREFIX)
    app.include_router(profiles.router, prefix=API_PREFIX)
    app.include_router(profiles.skill_matches_router, prefix=API_PREFIX)
    # The client generator assigns shared models to their first route tag.
    app.include_router(admin.user_directory_router, prefix=API_PREFIX)
    app.include_router(ai.assistant_router, prefix=API_PREFIX)
    app.include_router(ai.assistant_stream_router, prefix=API_PREFIX)
    app.include_router(ai.assistant_action_router, prefix=API_PREFIX)

    # The last added middleware is the outermost: the request ID is set
    # before the access log record is written.
    app.add_middleware(AccessLogMiddleware)
    app.add_middleware(HttpMetricsMiddleware, metrics=metrics)
    app.add_middleware(CorrelationIdMiddleware)
    browser_origins = settings.panel_allowed_origins + settings.web_allowed_origins
    if browser_origins:
        app.add_middleware(
            CORSMiddleware,
            allow_origins=browser_origins,
            allow_credentials=True,
            allow_methods=["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE"],
            allow_headers=["*"],
            expose_headers=["Content-Disposition"],
        )
    # Outermost: everything below sees the client address and scheme from
    # X-Forwarded-* of a trusted reverse proxy, e.g. the sign-in IP limit.
    app.add_middleware(ProxyHeadersMiddleware, trusted_hosts=settings.trusted_proxies)
    return app
