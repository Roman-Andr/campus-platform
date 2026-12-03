"""Read the authenticated caller's remaining AI quota."""

from fastapi import Request, Response

from campus.core.web import DbSession, api_router
from campus.core.web.auth import CurrentUser
from campus.modules.ai.usage import AiUsage, read_usage

router = api_router(tags=["AI"])


@router.get("/me/ai/usage")
async def get_my_ai_usage(
    request: Request, response: Response, session: DbSession, principal: CurrentUser
) -> AiUsage:
    response.headers["Cache-Control"] = "private, no-store"
    return await read_usage(session, principal.user_id, request.app.state.settings)
