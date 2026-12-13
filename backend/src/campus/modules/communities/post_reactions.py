"""Aggregate reactions on one visible post or poll of a community page."""

from collections.abc import Callable
from uuid import UUID

from fastapi import Depends, Response
from sqlalchemy.sql.expression import Exists

from campus.core.web import DbSession, api_router, replayed_response
from campus.modules.communities.post_comments import read_thread, visible_thread
from campus.modules.identity import Permissions
from campus.modules.publications import (
    PublicationReactionInput,
    PublicationReactionKind,
    PublicationReactionState,
    lock_publication_reactor,
    read_profiled_publication_reactions,
    require_publication_reaction_write,
    set_publication_reaction,
)

router = api_router(prefix="/{page_id}/posts/{post_id}")


@router.get("/reactions")
async def read_page_reactions(
    page_id: UUID,
    post_id: UUID,
    response: Response,
    session: DbSession,
    actor: Permissions,
) -> PublicationReactionState:
    response.headers["Cache-Control"] = "private, no-store"
    page, post = await read_thread(session, actor, page_id, post_id)
    return await read_profiled_publication_reactions(
        session,
        post.id,
        actor.user_id,
        audience=visible_thread(page.id, post.id, actor),
    )


async def _write_audience(
    page_id: UUID,
    post_id: UUID,
    session: DbSession,
    actor: Permissions,
) -> Callable[[], Exists]:
    await lock_publication_reactor(session, actor.user_id)
    page, post = await read_thread(session, actor, page_id, post_id, lock=True)
    return lambda: visible_thread(page.id, post.id, actor)


async def _allow_replay(
    page_id: UUID,
    post_id: UUID,
    session: DbSession,
    actor: Permissions,
) -> None:
    if replayed_response() is not None:
        await require_publication_reaction_write(
            session,
            post_id,
            actor.user_id,
            audience=await _write_audience(page_id, post_id, session, actor),
        )


async def _set(
    page_id: UUID,
    post_id: UUID,
    session: DbSession,
    actor: Permissions,
    kind: PublicationReactionKind | None,
) -> None:
    await set_publication_reaction(
        session,
        post_id,
        actor.user_id,
        kind=kind,
        audience=await _write_audience(page_id, post_id, session, actor),
    )


@router.put("/reaction", status_code=204, dependencies=[Depends(_allow_replay)])
async def set_page_reaction(
    page_id: UUID,
    post_id: UUID,
    data: PublicationReactionInput,
    session: DbSession,
    actor: Permissions,
) -> None:
    await _set(page_id, post_id, session, actor, data.kind)


@router.delete("/reaction", status_code=204, dependencies=[Depends(_allow_replay)])
async def remove_page_reaction(
    page_id: UUID,
    post_id: UUID,
    session: DbSession,
    actor: Permissions,
) -> None:
    await _set(page_id, post_id, session, actor, None)
