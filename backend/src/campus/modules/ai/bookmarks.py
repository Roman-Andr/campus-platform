"""Global saved pointers to retained messages, independent of dialog pins."""

from enum import StrEnum
from typing import Annotated
from unicodedata import category
from uuid import UUID

from fastapi import APIRouter, Request, Response
from pydantic import BaseModel, StringConstraints
from sqlalchemy import ColumnElement, Select, and_, delete, or_, select
from sqlalchemy.dialects.postgresql import array

from campus.core import clock
from campus.core.config import Settings
from campus.core.web import (
    ApiRoute,
    CurrentUser,
    DbSession,
    Instant,
    Page,
    PageQuery,
    Problem,
    ProblemError,
    paginate,
)
from campus.core.web.problems import NOT_FOUND, VALIDATION_FAILED
from campus.modules.ai.attachments import owned_photos
from campus.modules.ai.conversations import lock_assistant_owner, require_active_owner
from campus.modules.ai.models import (
    AssistantBookmark,
    AssistantConversation,
    AssistantTurn,
)
from campus.modules.ai.pins import retained_turns

BOOKMARKS = "/me/assistant/bookmarks"
BOOKMARK = BOOKMARKS + "/{turn_id}/{part}"
PRIVATE = "private, no-store"


class BookmarkRoute(ApiRoute):
    # A bookmark is a setter on a unique pointer. An old response snapshot
    # must never outlive a cleared or expired source.
    stores_mutation_response = False


router = APIRouter(route_class=BookmarkRoute)


class AssistantBookmarkPart(StrEnum):
    PROMPT = "prompt"
    ANSWER = "answer"


class AssistantBookmarkLabel(BaseModel):
    # An omitted/null label saves a pointer without renaming an existing one.
    # An explicit empty label resets it to the display default.
    label: (
        Annotated[str, StringConstraints(strip_whitespace=True, max_length=80)] | None
    ) = None


class AssistantBookmarkOutput(BaseModel):
    id: UUID
    conversation_id: UUID
    turn_id: UUID
    part: AssistantBookmarkPart
    label: str | None
    created_at: Instant


def _retained_turns(user_id: UUID, settings: Settings) -> Select[AssistantTurn]:
    # Temporary exchanges are not AssistantTurn rows. The conversation join
    # also rejects tombstones before a caller can observe any pointer.
    return (
        select(AssistantTurn)
        .join(
            AssistantConversation,
            AssistantConversation.id == AssistantTurn.conversation_id,
        )
        .where(
            AssistantTurn.user_id == user_id,
            AssistantConversation.user_id == user_id,
            AssistantConversation.deleted_at.is_(None),
            *retained_turns(settings),
        )
    )


def _visible_parts(user_id: UUID) -> tuple[ColumnElement[bool], ColumnElement[bool]]:
    from campus.modules.files import File  # noqa: PLC0415

    text = AssistantTurn.prompt.regexp_match(r"[^[:space:]]")
    photo = (
        owned_photos(user_id)
        .with_only_columns(File.id)
        .where(
            File.status == "ready",
            File.expires_at > clock.now(),
            AssistantTurn.photo_ids.contains(array([File.id])),
        )
        .correlate(AssistantTurn)
        .exists()
    )
    return or_(text, photo), and_(
        text, AssistantTurn.answer.regexp_match(r"[^[:space:]]")
    )


@router.get(BOOKMARKS)
async def list_assistant_bookmarks(
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    page: PageQuery,
) -> Page[AssistantBookmarkOutput]:
    """List saved pointers across the owner's ordinary conversations."""
    response.headers["Cache-Control"] = PRIVATE
    user_id = principal.user_id
    settings: Settings = request.app.state.settings
    prompt, answer = _visible_parts(user_id)
    retained = _retained_turns(user_id, settings).where(
        AssistantTurn.id == AssistantBookmark.turn_id,
        or_(
            and_(AssistantBookmark.part == AssistantBookmarkPart.PROMPT, prompt),
            and_(AssistantBookmark.part == AssistantBookmarkPart.ANSWER, answer),
        ),
    )
    bookmarks = (
        select(AssistantBookmark)
        .where(AssistantBookmark.user_id == user_id, retained.exists())
        .order_by(AssistantBookmark.created_at.desc(), AssistantBookmark.id.desc())
    )
    return await paginate(
        session,
        bookmarks,
        page,
        AssistantBookmarkOutput,
        settings=settings,
        context=f"assistant-bookmarks:{user_id}",
    )


@router.put(BOOKMARK, responses={404: {"model": Problem}})
async def save_assistant_bookmark(  # noqa: PLR0913, PLR0917 - route context, pointer and label
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    turn_id: UUID,
    part: AssistantBookmarkPart,
    body: AssistantBookmarkLabel,
) -> AssistantBookmarkOutput:
    """Save a completed message part once, or set its private bookmark label."""
    response.headers["Cache-Control"] = PRIVATE
    user_id = principal.user_id
    settings: Settings = request.app.state.settings
    if body.label is not None and any(category(char) == "Cc" for char in body.label):
        raise ProblemError(VALIDATION_FAILED)

    await lock_assistant_owner(session, user_id)
    await require_active_owner(session, user_id)
    prompt, answer = _visible_parts(user_id)
    turn = await session.scalar(
        _retained_turns(user_id, settings)
        .where(
            AssistantTurn.id == turn_id,
            prompt if part is AssistantBookmarkPart.PROMPT else answer,
        )
        .with_for_update(of=AssistantTurn)
    )
    if turn is None:
        raise ProblemError(NOT_FOUND)

    row = await session.scalar(
        select(AssistantBookmark).where(
            AssistantBookmark.user_id == user_id,
            AssistantBookmark.turn_id == turn_id,
            AssistantBookmark.part == part.value,
        )
    )
    if row is None:
        row = AssistantBookmark(
            user_id=user_id,
            turn_id=turn_id,
            part=part.value,
            label=body.label or None,
        )
        session.add(row)
    elif body.label is not None:
        row.label = body.label or None
    await session.flush()
    return AssistantBookmarkOutput(
        id=row.id,
        conversation_id=turn.conversation_id,
        turn_id=row.turn_id,
        part=part,
        label=row.label,
        created_at=row.created_at,
    )


@router.delete(BOOKMARK, status_code=204)
async def delete_assistant_bookmark(
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    turn_id: UUID,
    part: AssistantBookmarkPart,
) -> None:
    """Remove the owner's pointer without altering the original message."""
    response.headers["Cache-Control"] = PRIVATE
    user_id = principal.user_id
    await lock_assistant_owner(session, user_id)
    await session.execute(
        delete(AssistantBookmark).where(
            AssistantBookmark.user_id == user_id,
            AssistantBookmark.turn_id == turn_id,
            AssistantBookmark.part == part.value,
        )
    )
