"""Project and resolve quotes for one authenticated retained assistant turn."""

from typing import Literal
from uuid import UUID

from fastapi import APIRouter, Request, Response
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Settings
from campus.core.web import CurrentUser, DbSession, Problem, ProblemError, api_router
from campus.core.web.auth import digest
from campus.core.web.problems import NOT_FOUND
from campus.modules.ai.conversations import (
    conversation_turns,
    get_conversation,
    lock_assistant_owner,
    require_active_owner,
)
from campus.modules.ai.models import AssistantTurn
from campus.modules.ai.quote_projection import (
    QuoteLocator,
    QuoteScope,
    quote_fragments,
    resolve_quote,
)

router: APIRouter = api_router()


class AssistantQuoteFragment(BaseModel):
    ordinal: int
    text: str
    digest: str


class AssistantQuoteFragments(BaseModel):
    version: Literal["v1"] = "v1"
    fragments: list[AssistantQuoteFragment]


def _fragment_key(settings: Settings) -> bytes:
    return bytes.fromhex(digest(settings, "assistant-visible-quote-key-v1"))


async def _retained_answer(
    session: AsyncSession, settings: Settings, scope: QuoteScope
) -> str:
    cutoff = clock.now() - settings.assistant_history_retention
    answer = await session.scalar(
        select(AssistantTurn.answer).where(
            *conversation_turns(scope.owner_id, scope.conversation_id),
            AssistantTurn.id == scope.turn_id,
            AssistantTurn.answer.is_not(None),
            AssistantTurn.created_at > cutoff,
        )
    )
    if not answer:
        raise ProblemError(NOT_FOUND)
    return answer


async def bind_assistant_quote(  # noqa: PLR0913 - owner, scope and replay binding
    session: AsyncSession,
    settings: Settings,
    owner_id: UUID,
    conversation_id: UUID,
    *,
    locator: QuoteLocator | None,
    reference: dict[str, str],
) -> str | None:
    """Resolve under the caller's lock, before augmenting the replay binding."""
    if locator is None:
        return None
    scope = QuoteScope(owner_id, conversation_id, locator.turn_id)
    answer = await _retained_answer(session, settings, scope)
    selected = resolve_quote(answer, scope, _fragment_key(settings), locator)
    if selected is None:
        raise ProblemError(NOT_FOUND)
    reference["quote_v1_digest"] = digest(
        settings, f"assistant-quote-v1:{locator.model_dump_json()}"
    )
    return selected


@router.get(
    "/me/assistant/messages/{turn_id}/quote-fragments",
    responses={404: {"model": Problem}},
)
async def list_assistant_quote_fragments(  # noqa: PLR0913 - route and scope
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    turn_id: UUID,
    *,
    conversation_id: UUID,
) -> AssistantQuoteFragments:
    """Read quoteable plain fragments from one retained private answer."""
    response.headers["Cache-Control"] = "private, no-store"
    settings: Settings = request.app.state.settings
    owner = principal.user_id
    await lock_assistant_owner(session, owner)
    await require_active_owner(session, owner)
    await get_conversation(session, owner, conversation_id)
    scope = QuoteScope(owner, conversation_id, turn_id)
    answer = await _retained_answer(session, settings, scope)
    return AssistantQuoteFragments(
        fragments=[
            AssistantQuoteFragment(
                ordinal=fragment.ordinal, text=fragment.text, digest=fragment.digest
            )
            for fragment in quote_fragments(answer, scope, _fragment_key(settings))
        ]
    )
