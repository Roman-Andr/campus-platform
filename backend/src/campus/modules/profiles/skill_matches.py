"""Reciprocal skill suggestions within the viewer's campus."""

import base64
import hmac
from uuid import UUID

from fastapi import Request, Response
from pydantic import BaseModel, Field
from sqlalchemy import ColumnElement, and_, func, literal, select
from sqlalchemy.dialects.postgresql import distinct_on, insert
from sqlalchemy.engine import Row
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import Bundle
from sqlalchemy.sql.selectable import Subquery

from campus.core.config import Locale, Settings
from campus.core.sealing import Keyring, SealedValueUnreadableError
from campus.core.web import (
    CurrentUser,
    DbSession,
    Page,
    PageParams,
    PageQuery,
    Problem,
    ProblemError,
    api_router,
    paginate,
    request_locale,
)
from campus.core.web.pagination import INVALID_CURSOR, cursor_key
from campus.core.web.problems import NOT_FOUND
from campus.modules.ai import embedding_model, service_embeddings_available
from campus.modules.files import profile_photos
from campus.modules.identity import (
    HiddenSkillMatch,
    Session,
    SkillKind,
    SkillTag,
    SkillTagOutput,
    User,
    UserSkill,
    active_account_block_exists,
    ai_provider_allowed,
    contact_block_exists,
)
from campus.modules.profiles.skill_embeddings import SkillEmbedding, current_embedding
from campus.modules.university import AccountType

router = api_router(
    prefix="/me/skill-matches",
    tags=["Skill matches"],
    responses={401: {"model": Problem, "description": "Not signed in."}},
)


class SkillMatchTagOutput(SkillTagOutput):
    viewer_tag_name: str | None = Field(
        default=None,
        description="The localized name of the viewer's corresponding tag for a "
        "semantic match. Null for an exact match.",
    )


class SkillMatchOutput(BaseModel):
    id: UUID
    first_name: str
    last_name: str
    avatar_url: str | None = Field(description="Signed link to the profile preview.")
    can: list[SkillMatchTagOutput] = Field(
        description="Skills the suggested member can teach and the viewer wants."
    )
    wants: list[SkillMatchTagOutput] = Field(
        description="Skills the suggested member wants and the viewer can teach."
    )


class _MatchRow(BaseModel):
    id: UUID
    first_name: str
    last_name: str
    can_tags: dict[UUID, UUID]
    wants_tags: dict[UUID, UUID]


def visible_skill_people(viewer: User) -> ColumnElement[bool]:
    return and_(
        User.id != viewer.id,
        User.city_id == viewer.city_id,
        User.account_type.in_(tuple(AccountType)),
        User.anonymized_at.is_(None),
        User.deletion_due_at.is_(None),
        ~contact_block_exists(viewer.id, User.id),
        ~active_account_block_exists(User.id),
    )


async def _viewer(session: AsyncSession, user_id: UUID) -> User | None:
    user = await session.get(User, user_id)
    if (
        user is None
        or user.city_id is None
        or user.account_type not in tuple(AccountType)
        or user.deletion_due_at is not None
        or user.anonymized_at is not None
    ):
        return None
    return user


def _matching_tags(viewer_id: UUID, model: str, min_similarity: float) -> Subquery:
    mine = (
        select(UserSkill.kind, UserSkill.tag_id)
        .where(UserSkill.user_id == viewer_id)
        .cte()
    )
    exact = select(
        mine.c.kind,
        mine.c.tag_id.label("viewer_tag_id"),
        mine.c.tag_id.label("candidate_tag_id"),
        literal(-1.0).label("distance"),
    )
    if not model:
        return exact.subquery()

    valid = (
        select(
            SkillEmbedding.tag_id, SkillEmbedding.embedding, SkillEmbedding.dimensions
        )
        .join(SkillTag, current_embedding(model))
        .cte()
    )
    source = valid.alias()
    distance = source.c.embedding.cosine_distance(valid.c.embedding)
    similar = (
        select(mine.c.kind, source.c.tag_id, valid.c.tag_id, distance)
        .join(source, source.c.tag_id == mine.c.tag_id)
        .join(valid, valid.c.dimensions == source.c.dimensions)
        .where(
            source.c.tag_id != valid.c.tag_id,
            distance <= 1 - min_similarity,
        )
    )
    edges = exact.union_all(similar).subquery()
    # One score contribution per candidate tag and direction, as in exact
    # matching. Prefer an exact tag, then the closest viewer tag.
    return (
        select(edges.c.kind, edges.c.viewer_tag_id, edges.c.candidate_tag_id)
        .ext(distinct_on(edges.c.kind, edges.c.candidate_tag_id))
        .order_by(
            edges.c.kind,
            edges.c.candidate_tag_id,
            edges.c.distance,
            edges.c.viewer_tag_id,
        )
        .subquery()
    )


async def _ranked_matches(
    session: AsyncSession, viewer: User, page: PageParams, settings: Settings
) -> Page[_MatchRow]:
    model = embedding_model(settings)
    if model and not (
        (settings.ai_embedding_local or await ai_provider_allowed(session, viewer.id))
        and await service_embeddings_available(session, settings)
    ):
        model = ""
    matching = _matching_tags(viewer.id, model, settings.skill_match_min_similarity)
    can = UserSkill.kind == SkillKind.CAN
    wants = UserSkill.kind == SkillKind.WANTS
    score = func.count()
    tag_pairs = func.jsonb_object_agg(UserSkill.tag_id, matching.c.viewer_tag_id)
    matches = (
        select(
            UserSkill.user_id,
            score.label("score"),
            tag_pairs.filter(can).label("can_tags"),
            tag_pairs.filter(wants).label("wants_tags"),
        )
        .join(
            matching,
            and_(
                matching.c.candidate_tag_id == UserSkill.tag_id,
                matching.c.kind != UserSkill.kind,
            ),
        )
        .where(UserSkill.user_id != viewer.id)
        .group_by(UserSkill.user_id)
        .having(
            func.count().filter(can) > 0,
            func.count().filter(wants) > 0,
            score >= settings.skill_match_min_matches,
        )
        .subquery()
    )
    device_activity = (
        select(func.max(Session.updated_at))
        .where(Session.user_id == User.id, Session.revoked_at.is_(None))
        .scalar_subquery()
    )
    activity = func.greatest(User.created_at, User.last_sign_in_at, device_activity)
    dismissal = (
        select(HiddenSkillMatch.match_id)
        .where(
            HiddenSkillMatch.user_id == viewer.id,
            HiddenSkillMatch.match_id == User.id,
        )
        .exists()
    )
    summary: Bundle[Row[object]] = Bundle(
        "match",
        User.id,
        User.first_name,
        User.last_name,
        matches.c.can_tags,
        matches.c.wants_tags,
    )
    query = (
        select(summary)
        .select_from(User)
        .join(matches, matches.c.user_id == User.id)
        .where(visible_skill_people(viewer), ~dismissal)
        .order_by(matches.c.score.desc(), activity.desc(), User.id.desc())
    )
    # The keyset contains another member's last activity. Keep that data
    # private even when the client or assistant reads the page cursor.
    cipher = Keyring([hmac.digest(cursor_key(settings), b"skill-matches", "sha256")])
    if page.cursor is not None:
        try:
            sealed = base64.b64decode(page.cursor, altchars=b"-_", validate=True)
            bookmark = cipher.open(sealed, viewer.id.bytes).decode()
        except ValueError, SealedValueUnreadableError:
            raise ProblemError(INVALID_CURSOR) from None
        page = PageParams(page.size, bookmark)
    result = await paginate(
        session,
        query,
        page,
        _MatchRow,
        settings=settings,
        context=f"skill-matches:{viewer.id}:{viewer.city_id}:{settings.skill_match_min_matches}",
    )
    if result.next_page is not None:
        sealed = cipher.seal(result.next_page.encode(), viewer.id.bytes)
        result.next_page = base64.urlsafe_b64encode(sealed).decode()
    return result


async def _matched_tags(
    session: AsyncSession, rows: list[_MatchRow], locale: Locale
) -> dict[UUID, SkillTagOutput]:
    ids = {
        tag_id
        for row in rows
        for pairs in (row.can_tags, row.wants_tags)
        for pair in pairs.items()
        for tag_id in pair
    }
    if not ids:
        return {}
    tags = await session.scalars(
        select(SkillTag)
        .where(SkillTag.id.in_(ids))
        .order_by(func.lower(SkillTag.name_column(locale)), SkillTag.id)
    )
    return {
        tag.id: SkillTagOutput(id=tag.id, code=tag.code, name=tag.name_in(locale))
        for tag in tags
    }


def _tag_matches(
    tags: dict[UUID, SkillTagOutput], pairs: dict[UUID, UUID]
) -> list[SkillMatchTagOutput]:
    return [
        SkillMatchTagOutput(
            id=tag_id,
            code=tag.code,
            name=tag.name,
            viewer_tag_name=(
                tags[pairs[tag_id]].name
                if pairs[tag_id] != tag_id and pairs[tag_id] in tags
                else None
            ),
        )
        for tag_id, tag in tags.items()
        if tag_id in pairs
    ]


@router.get("", responses={400: {"model": Problem}})
async def list_skill_matches(  # noqa: PLR0913 - request, actor and pagination
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
    page: PageQuery,
    *,
    preview: bool = False,
) -> Page[SkillMatchOutput]:
    """List visible people with reciprocal profile skills, ranked by
    total matches and then recent activity. The feed preview uses the
    configured preview size as its upper limit.
    """
    settings: Settings = request.app.state.settings
    locale = request_locale(request)
    response.headers["Content-Language"] = locale
    response.headers["Vary"] = "Accept-Language"
    response.headers["Cache-Control"] = "private, no-store"
    viewer = await _viewer(session, principal.user_id)
    if viewer is None:
        return Page[SkillMatchOutput](items=[], next_page=None)
    if preview:
        page = PageParams(
            min(page.size, settings.skill_match_preview_size), page.cursor
        )
    result = await _ranked_matches(session, viewer, page, settings)
    tags = await _matched_tags(session, result.items, locale)
    photos = await profile_photos(session, settings, [row.id for row in result.items])
    return Page[SkillMatchOutput](
        items=[
            SkillMatchOutput(
                id=row.id,
                first_name=row.first_name,
                last_name=row.last_name,
                avatar_url=photos[row.id].preview_url if row.id in photos else None,
                can=_tag_matches(tags, row.can_tags),
                wants=_tag_matches(tags, row.wants_tags),
            )
            for row in result.items
        ],
        next_page=result.next_page,
    )


@router.put("/{match_id}/hidden", status_code=204, responses={404: {"model": Problem}})
async def hide_skill_match(
    match_id: UUID, session: DbSession, principal: CurrentUser
) -> Response:
    """Dismiss a profile from the signed-in member's skill suggestions."""
    viewer = await _viewer(session, principal.user_id)
    if viewer is None:
        raise ProblemError(NOT_FOUND)
    target = await session.scalar(
        select(User.id)
        .where(User.id == match_id, visible_skill_people(viewer))
        .with_for_update(read=True, of=User)
    )
    if target is None:
        raise ProblemError(NOT_FOUND)
    await session.execute(
        insert(HiddenSkillMatch)
        .values(user_id=viewer.id, match_id=target)
        .on_conflict_do_nothing()
    )
    return Response(status_code=204)
