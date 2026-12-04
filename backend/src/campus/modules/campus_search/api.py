"""Search campus content without answer generation."""

from enum import StrEnum
from typing import Annotated
from uuid import UUID

from fastapi import Query, Request, Response
from pydantic import BaseModel, Field
from sqlalchemy import select

from campus.core import clock
from campus.core.config import Settings
from campus.core.web import (
    DbSession,
    Page,
    PageQuery,
    Problem,
    ProblemError,
    api_router,
    request_locale,
)
from campus.core.web.problems import VALIDATION_FAILED, field_error
from campus.modules.ai import embedding_model, policy_row, query_embedding
from campus.modules.campus_search.cursor import decode_cursor, encode_cursor
from campus.modules.campus_search.ranking import live_results, ranked_candidates
from campus.modules.forum import forum_search
from campus.modules.identity import ProfiledUser, ai_provider_allowed
from campus.modules.profiles import skill_search
from campus.modules.reference import reference_search

router = api_router(prefix="/campus-search", tags=["Campus search"])


class CampusSearchScope(StrEnum):
    FORUM = "forum"
    SKILLS = "skills"
    REFERENCE = "reference"


class CampusSearchHit(BaseModel):
    id: UUID = Field(description="Topic, reply, profile or reference fragment ID.")
    title: str
    snippet: str = Field(description="Matched text or localized teaching skill.")
    topic_id: UUID | None = Field(
        description="Parent forum topic for a forum or community reference hit."
    )


@router.get("", responses={400: {"model": Problem}, 422: {"model": Problem}})
async def search_campus(  # noqa: PLR0913 - request, actor, search and page
    *,
    request: Request,
    response: Response,
    session: DbSession,
    principal: ProfiledUser,
    scope: CampusSearchScope,
    q: Annotated[str, Query(min_length=1)],
    page: PageQuery,
) -> Page[CampusSearchHit]:
    """Find forum posts, teachers or reference passages, ordered by relevance."""
    settings: Settings = request.app.state.settings
    locale = request_locale(request)
    response.headers["Cache-Control"] = "private, no-store"
    response.headers["Content-Language"] = locale
    response.headers["Vary"] = "Accept-Language"
    q = q.strip()
    limit = settings.campus_search_query_max_length
    if len(q) > limit:
        error = {
            "type": "string_too_long",
            "loc": ("query", "q"),
            "ctx": {"max_length": limit},
        }
        raise ProblemError(VALIDATION_FAILED, errors=[field_error(error, locale)])
    if not q or "\x00" in q:
        return Page[CampusSearchHit](items=[], next_page=None)

    user_id = principal.user_id
    model = embedding_model(settings)
    snapshot = clock.now()
    context = f"{user_id}:{scope}:{locale}:{q}".encode()
    allow_semantic = bool(
        model
        and (await policy_row(session)).enabled
        and await ai_provider_allowed(session, user_id)
    )

    match scope:
        case CampusSearchScope.FORUM:
            query = await forum_search(session, user_id, q, model)
            similarity = settings.listing_search_min_similarity
        case CampusSearchScope.SKILLS:
            query = await skill_search(session, user_id, q, model, locale)
            similarity = settings.skill_match_min_similarity
        case CampusSearchScope.REFERENCE:
            query = await reference_search(session, user_id, q, model, settings)
            similarity = settings.reference_semantic_threshold
    documents = query.subquery()

    if page.cursor is None:
        embedding = None
        if allow_semantic and await session.scalar(
            select(
                select(documents.c.id)
                .where(documents.c.embedding.is_not(None))
                .exists()
            )
        ):
            embedding = await query_embedding(
                request.app.state.session_factory, settings, user_id, q, model
            )
        candidates = await ranked_candidates(
            session, documents, settings, embedding, similarity
        )
    else:
        snapshot, candidates = decode_cursor(settings, context, page.cursor)

    live = await live_results(session, documents, candidates, snapshot, allow_semantic)
    available = [item for item in candidates if item.id in live]
    remaining = available[page.size :]
    return Page[CampusSearchHit](
        items=[
            CampusSearchHit.model_validate(live[item.id], from_attributes=True)
            for item in available[: page.size]
        ],
        next_page=encode_cursor(settings, context, snapshot, remaining)
        if remaining
        else None,
    )
