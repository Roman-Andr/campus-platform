"""Forum topic reaction routes; comments are not reaction targets."""

from uuid import UUID

from fastapi import Depends, Response
from sqlalchemy import and_, or_, select
from sqlalchemy.sql.expression import Exists

from campus.core.web import DbSession, api_router, replayed_response
from campus.modules.identity import (
    Affiliation,
    Permissions,
    User,
    confirmed_area_filters,
)
from campus.modules.publications import (
    ForumSection,
    Publication,
    PublicationReactionInput,
    PublicationReactionKind,
    PublicationReactionState,
    lock_publication_reactor,
    read_profiled_publication_reactions,
    require_publication_reaction_write,
    set_publication_reaction,
)

router = api_router(prefix="/topics/{topic_id}")


def _audience() -> Exists:
    affiliation = (
        select(Affiliation.id)
        .where(
            Affiliation.user_id == User.id,
            *confirmed_area_filters(User.dormitory_id, User.faculty_id),
            or_(
                Affiliation.dormitory_id == ForumSection.dormitory_id,
                Affiliation.faculty_id == ForumSection.faculty_id,
            ),
        )
        .correlate(User, ForumSection)
        .exists()
    )
    return (
        select(ForumSection.id)
        .where(
            Publication.kind == "topic",
            ForumSection.id == Publication.forum_section_id,
            or_(
                and_(
                    ForumSection.dormitory_id.is_(None),
                    ForumSection.faculty_id.is_(None),
                ),
                affiliation,
            ),
        )
        .correlate(Publication, User)
        .exists()
    )


@router.get("/reactions")
async def read_topic_reactions(
    topic_id: UUID,
    response: Response,
    session: DbSession,
    actor: Permissions,
) -> PublicationReactionState:
    response.headers["Cache-Control"] = "private, no-store"
    return await read_profiled_publication_reactions(
        session, topic_id, actor.user_id, audience=_audience()
    )


async def _allow_replay(topic_id: UUID, session: DbSession, actor: Permissions) -> None:
    if replayed_response() is not None:
        await lock_publication_reactor(session, actor.user_id)
        await require_publication_reaction_write(
            session, topic_id, actor.user_id, audience=_audience
        )


async def _set(
    topic_id: UUID,
    session: DbSession,
    actor: Permissions,
    kind: PublicationReactionKind | None,
) -> None:
    await lock_publication_reactor(session, actor.user_id)
    await set_publication_reaction(
        session, topic_id, actor.user_id, kind=kind, audience=_audience
    )


@router.put("/reaction", status_code=204, dependencies=[Depends(_allow_replay)])
async def set_topic_reaction(
    topic_id: UUID,
    data: PublicationReactionInput,
    session: DbSession,
    actor: Permissions,
) -> None:
    await _set(topic_id, session, actor, data.kind)


@router.delete("/reaction", status_code=204, dependencies=[Depends(_allow_replay)])
async def remove_topic_reaction(
    topic_id: UUID, session: DbSession, actor: Permissions
) -> None:
    await _set(topic_id, session, actor, None)
