"""Read AI usage and translate user-visible text on demand."""

from fastapi import APIRouter, Request, Response
from redis.exceptions import RedisError

from campus.core.config import Settings
from campus.core.web import (
    ApiRoute,
    CurrentUser,
    DbSession,
    Problem,
    ProblemError,
    RedisClient,
    api_router,
)
from campus.modules.ai.gateway import AiGateway
from campus.modules.ai.problems import AI_UNAVAILABLE
from campus.modules.ai.provider_health import TextProviderHealth, check_text_available
from campus.modules.ai.summaries import SummaryOutput, SummaryRequest, SummaryService
from campus.modules.ai.translation import (
    TranslationOutput,
    TranslationRequest,
    translate_object,
)
from campus.modules.ai.usage import AiUsage, read_usage


class AiReadRoute(ApiRoute):
    """The POST reads user content and only updates the internal cache and quota."""

    requires_idempotency_key = False


router = api_router(tags=["AI"])
ai_read_router = APIRouter(route_class=AiReadRoute)


@router.get("/me/ai/usage")
async def get_my_ai_usage(
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    redis: RedisClient,
) -> AiUsage:
    response.headers["Cache-Control"] = "private, no-store"
    settings: Settings = request.app.state.settings
    usage = await read_usage(session, principal.user_id, settings)
    try:
        await check_text_available(
            session,
            principal.user_id,
            settings,
            usage,
            TextProviderHealth(redis, settings),
        )
    except ProblemError, RedisError:
        available = False
    else:
        available = True
    return usage.model_copy(update={"translation_available": available})


@ai_read_router.post(
    "/translations",
    responses={
        403: {
            "model": Problem,
            "description": "AI provider or document consent required",
        },
        404: {"model": Problem, "description": "Text not found or not readable"},
        429: {"model": Problem, "description": "AI quota exceeded"},
        503: {"model": Problem, "description": "AI temporarily unavailable"},
    },
)
async def translate_user_text(  # noqa: PLR0913 - request dependencies
    *,
    data: TranslationRequest,
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    redis: RedisClient,
) -> TranslationOutput:
    """Translate a readable text field into the current interface language."""
    response.headers["Cache-Control"] = "private, no-store"
    settings: Settings = request.app.state.settings
    health = TextProviderHealth(redis, settings)
    usage = await read_usage(session, principal.user_id, settings)
    try:
        await check_text_available(session, principal.user_id, settings, usage, health)
    except RedisError:
        raise ProblemError(AI_UNAVAILABLE) from None
    gateway = AiGateway(request.app.state.session_factory, settings, text_health=health)
    return await translate_object(
        session,
        principal,
        data,
        settings=settings,
        redis=redis,
        gateway=gateway,
        health=health,
    )


@ai_read_router.post(
    "/discussion-summaries",
    responses={
        403: {"model": Problem, "description": "AI provider consent required"},
        404: {"model": Problem, "description": "Discussion unavailable or empty"},
        409: {"model": Problem, "description": "Chat summaries unavailable"},
        429: {"model": Problem, "description": "AI quota exceeded"},
        503: {"model": Problem, "description": "AI temporarily unavailable"},
    },
)
async def summarize_discussion(  # noqa: PLR0913 - request dependencies
    *,
    data: SummaryRequest,
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    redis: RedisClient,
) -> SummaryOutput:
    """Summarize a visible forum topic or an opted-in group chat."""
    response.headers["Cache-Control"] = "private, no-store"
    settings: Settings = request.app.state.settings
    health = TextProviderHealth(redis, settings)
    gateway = AiGateway(request.app.state.session_factory, settings, text_health=health)
    return await SummaryService(settings, redis, gateway, health).summarize(
        session, principal.user_id, data
    )


router.include_router(ai_read_router)
