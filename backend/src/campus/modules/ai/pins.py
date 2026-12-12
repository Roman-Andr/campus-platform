"""Owner-only pointers to individual messages in retained assistant turns."""

from datetime import datetime
from enum import StrEnum
from uuid import UUID

from fastapi import APIRouter, Request, Response
from pydantic import BaseModel
from sqlalchemy import ColumnElement, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.web import (
    ApiRoute,
    CurrentUser,
    DbSession,
    Instant,
    Problem,
    ProblemError,
    ProblemType,
)
from campus.core.web.problems import NOT_FOUND
from campus.modules.ai.conversations import (
    conversation_turns,
    get_conversation,
    lock_assistant_owner,
    require_active_owner,
)
from campus.modules.ai.models import AssistantTurn

PINS = "/me/assistant/pins"
PIN = PINS + "/{turn_id}/{part}"
PIN_LIMIT = 5
PIN_LIMIT_REACHED = ProblemType(
    "assistant-pin-limit",
    409,
    N_("This conversation has reached the pinned message limit."),
    N_("Unpin a message before pinning another one."),
)


class AssistantPinsRoute(ApiRoute):
    # Repeating a setter is safe. Never replay an obsolete preview snapshot.
    stores_mutation_response = False


router = APIRouter(route_class=AssistantPinsRoute)


class AssistantMessagePart(StrEnum):
    PROMPT = "prompt"
    ANSWER = "answer"


class AssistantPin(BaseModel):
    turn_id: UUID
    part: AssistantMessagePart
    pinned_at: Instant
    preview: str


class AssistantPins(BaseModel):
    items: list[AssistantPin]
    limit: int = PIN_LIMIT


def retained_turns(
    settings: Settings,
) -> tuple[ColumnElement[bool], ColumnElement[bool]]:
    return (
        AssistantTurn.answer.is_not(None),
        AssistantTurn.created_at > clock.now() - settings.assistant_history_retention,
    )


def pin_times(
    turn: AssistantTurn,
) -> tuple[tuple[AssistantMessagePart, datetime | None], ...]:
    return (
        (AssistantMessagePart.PROMPT, turn.prompt_pinned_at),
        (AssistantMessagePart.ANSWER, turn.answer_pinned_at),
    )


async def read_pins(
    session: AsyncSession, settings: Settings, user_id: UUID, conversation_id: UUID
) -> AssistantPins:
    turns = await session.scalars(
        select(AssistantTurn).where(
            *conversation_turns(user_id, conversation_id),
            *retained_turns(settings),
            or_(
                AssistantTurn.prompt_pinned_at.is_not(None),
                AssistantTurn.answer_pinned_at.is_not(None),
            ),
        )
    )
    items = [
        AssistantPin(
            turn_id=turn.id,
            part=part,
            pinned_at=pinned_at,
            preview=" ".join(
                (
                    turn.prompt
                    if part is AssistantMessagePart.PROMPT
                    else turn.answer or ""
                )[:240].split()
            )[:100],
        )
        for turn in turns
        for part, pinned_at in pin_times(turn)
        if pinned_at is not None
    ]
    items.sort(key=lambda item: (item.pinned_at, item.turn_id, item.part), reverse=True)
    return AssistantPins(items=items)


async def _set_pin(  # noqa: PLR0913, PLR0917 - private route scope and mark to set
    request: Request,
    response: Response,
    session: AsyncSession,
    user_id: UUID,
    conversation_id: UUID | None,
    turn_id: UUID,
    part: AssistantMessagePart,
    *,
    pinned: bool,
) -> AssistantPins:
    response.headers["Cache-Control"] = "private, no-store"
    settings: Settings = request.app.state.settings
    await lock_assistant_owner(session, user_id)
    await require_active_owner(session, user_id)
    conversation = await get_conversation(session, user_id, conversation_id)
    turn = await session.scalar(
        select(AssistantTurn)
        .where(
            *conversation_turns(user_id, conversation.id),
            *retained_turns(settings),
            AssistantTurn.id == turn_id,
        )
        .with_for_update()
    )
    # A photo-only exchange is a user message; it has no assistant message.
    if turn is None or (part is AssistantMessagePart.ANSWER and not turn.prompt):
        raise ProblemError(NOT_FOUND)
    existing = dict(pin_times(turn))[part]
    snapshot = await read_pins(session, settings, user_id, conversation.id)
    if pinned == (existing is not None):
        return snapshot
    if pinned and len(snapshot.items) >= snapshot.limit:
        raise ProblemError(PIN_LIMIT_REACHED)
    target = clock.now() if pinned else None
    if part is AssistantMessagePart.PROMPT:
        turn.prompt_pinned_at = target
    else:
        turn.answer_pinned_at = target
    await session.flush()
    return await read_pins(session, settings, user_id, conversation.id)


@router.put(PIN, responses={404: {"model": Problem}, 409: {"model": Problem}})
async def pin_assistant_message(  # noqa: PLR0913, PLR0917 - normal route context
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    turn_id: UUID,
    part: AssistantMessagePart,
    *,
    conversation_id: UUID | None = None,
) -> AssistantPins:
    return await _set_pin(
        request,
        response,
        session,
        principal.user_id,
        conversation_id,
        turn_id,
        part,
        pinned=True,
    )


@router.delete(PIN, responses={404: {"model": Problem}})
async def unpin_assistant_message(  # noqa: PLR0913, PLR0917 - normal route context
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    turn_id: UUID,
    part: AssistantMessagePart,
    *,
    conversation_id: UUID | None = None,
) -> AssistantPins:
    return await _set_pin(
        request,
        response,
        session,
        principal.user_id,
        conversation_id,
        turn_id,
        part,
        pinned=False,
    )
