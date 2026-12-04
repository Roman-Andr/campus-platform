"""Search and activity tracking shared by the community page routes and worker."""

from enum import StrEnum
from uuid import UUID

from pydantic import BaseModel
from sqlalchemy import (
    ColumnElement,
    Interval,
    Row,
    any_,
    func,
    literal_column,
    select,
    update,
)
from sqlalchemy.dialects.postgresql import array
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import Bundle

from campus.core import clock
from campus.core.config import Settings
from campus.core.web import Instant
from campus.core.web.pagination import Page as CursorPage
from campus.core.web.pagination import PageParams, paginate, sort_by
from campus.modules.communities.media import photos
from campus.modules.files import File, PhotoOutput
from campus.modules.publications import (
    Page,
    PageEditor,
    PageKind,
    PostStatus,
    Publication,
)

KEYBOARD_EN = "qwertyuiop[]asdfghjkl;'zxcvbnm,.`"
KEYBOARD_RU = "йцукенгшщзхъфывапролджэячсмитьбюё"
KEYBOARD_TRANSLATIONS = (
    str.maketrans(KEYBOARD_EN, KEYBOARD_RU),
    str.maketrans(KEYBOARD_RU, KEYBOARD_EN),
)
CLUB = (Page.kind == PageKind.CLUB) & Page.deleted_at.is_(None)
LOWER_NAME = func.lower(Page.name)
LOWER_DESCRIPTION = func.lower(Page.description)


class ClubOrder(StrEnum):
    ACTIVITY = "-activity"
    NAME = "name"


class SimilarClub(BaseModel):
    id: UUID
    name: str
    frozen: bool


class ClubSuggestions(BaseModel):
    items: list[SimilarClub]


class ClubCard(SimilarClub):
    description: str
    inactive: bool
    last_published_at: Instant | None
    publication_count: int
    cover: PhotoOutput | None = None


def club_editor(user_id: UUID) -> ColumnElement[bool]:
    return (Page.owner_id == user_id) | (
        select(PageEditor.page_id)
        .where(PageEditor.page_id == Page.id, PageEditor.user_id == user_id)
        .exists()
    )


async def mark_inactive_clubs(session: AsyncSession, settings: Settings) -> int:
    # PostgreSQL rechecks these conditions after acquiring a row lock. A
    # concurrent publication updates the same row before it releases its lock.
    activity = func.timezone(
        "UTC", func.coalesce(Page.last_published_at, Page.created_at)
    )
    months = func.make_interval(0, settings.club_inactivity_months, type_=Interval())
    affected = await session.scalars(
        update(Page)
        .where(
            CLUB,
            ~Page.inactive,
            activity + months <= clock.now().replace(tzinfo=None),
        )
        .values(inactive=True)
        .returning(Page.id)
    )
    return len(affected.all())


def keyboard_terms(value: str) -> list[str]:
    term = value.lower()
    return list(
        dict.fromkeys(
            [term, *(term.translate(layout) for layout in KEYBOARD_TRANSLATIONS)]
        )
    )


async def set_name_threshold(session: AsyncSession, settings: Settings) -> None:
    await session.scalar(
        select(
            func.set_config(
                "pg_trgm.similarity_threshold",
                str(settings.club_similarity_threshold),
                True,
            )
        )
    )


async def suggest_clubs(
    session: AsyncSession, actor_id: UUID, name: str, settings: Settings
) -> ClubSuggestions:
    if not name:
        return ClubSuggestions(items=[])
    await set_name_threshold(session, settings)
    terms = keyboard_terms(name)
    score = func.greatest(*(func.similarity(LOWER_NAME, term) for term in terms))
    matches = await session.scalars(
        select(Page)
        .where(
            CLUB,
            ~Page.inactive | club_editor(actor_id),
            LOWER_NAME.bool_op("%")(any_(array(terms))),
        )
        .order_by(score.desc(), LOWER_NAME, Page.id)
        .limit(settings.club_suggestion_limit)
    )
    return ClubSuggestions(
        items=[
            SimilarClub.model_validate(club, from_attributes=True) for club in matches
        ]
    )


def search_clubs(search: str) -> ColumnElement[bool]:
    ru: ColumnElement[str] = literal_column("'russian'::regconfig")
    en: ColumnElement[str] = literal_column("'english'::regconfig")
    words = func.plainto_tsquery(ru, search).op("||")(func.plainto_tsquery(en, search))
    return (
        Page.search_vector.bool_op("@@")(words)
        | LOWER_NAME.bool_op("%")(any_(array(keyboard_terms(search))))
        | LOWER_DESCRIPTION.bool_op("%>")(search.lower())
    )


async def club_catalog(  # noqa: PLR0913, PLR0917 - search and paging context
    session: AsyncSession,
    actor_id: UUID,
    settings: Settings,
    page: PageParams,
    search: str,
    order: ClubOrder,
) -> CursorPage[ClubCard]:
    publication_count = (
        select(func.count())
        .select_from(Publication)
        .where(
            Publication.page_id == Page.id, Publication.status == PostStatus.PUBLISHED
        )
        .scalar_subquery()
    )
    summary: Bundle[Row[object]] = Bundle(
        "club",
        Page.id,
        Page.name,
        Page.description,
        Page.frozen,
        Page.inactive,
        Page.last_published_at,
        publication_count.label("publication_count"),
    )
    query = select(summary).select_from(Page).where(CLUB)
    if search:
        await set_name_threshold(session, settings)
        await session.scalar(
            select(
                func.set_config(
                    "pg_trgm.word_similarity_threshold",
                    str(settings.club_similarity_threshold),
                    True,
                )
            )
        )
        query = query.where(
            ~Page.inactive | club_editor(actor_id), search_clubs(search)
        )
    else:
        query = query.where(~Page.inactive)
    # Clubs that have never published follow clubs with a publication.
    activity = func.coalesce(
        Page.last_published_at, literal_column("'0001-01-01 00:00:00+00'::timestamptz")
    )
    query = sort_by(query, order, {"activity": activity, "name": LOWER_NAME}, Page.id)
    result = await paginate(
        session,
        query,
        page,
        ClubCard,
        settings=settings,
        context=f"clubs:{actor_id}:{search}",
    )
    cover_by_club = dict(
        (
            await session.execute(
                select(File.page_id, File.id).where(
                    File.page_id.in_([club.id for club in result.items])
                )
            )
        )
        .tuples()
        .all()
    )
    covers = {
        photo.id: photo
        for photo in await photos(session, list(cover_by_club.values()), settings)
    }
    for club in result.items:
        cover_id = cover_by_club.get(club.id)
        if cover_id is not None:
            club.cover = covers.get(cover_id)
    return result
