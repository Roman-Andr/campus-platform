"""Shared, placement-scoped reactions on ordinary publications.

Callers must supply a live SQL audience predicate correlated to Publication,
including the requested placement. They must authenticate and, for writes, take
the ordinary account and applicable page locks before calling this module. This
module does not implement HTTP replay or infer permissions from identifiers.
"""

from collections.abc import Callable
from uuid import UUID

from pydantic import BaseModel, ConfigDict
from sqlalchemy import ColumnElement, Select, delete, func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.anonymization import AccountAnonymized, on_account_anonymized
from campus.core.web import ProblemError
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import FORBIDDEN, User, active_account_block_exists
from campus.modules.publications.models import (
    PostStatus,
    Publication,
    PublicationReaction,
    PublicationReactionKind,
)

_WRITER_ACCOUNTS = frozenset({"student", "employee"})
_SUPPORTED_KINDS = ("topic", "post", "poll")


class PublicationReactionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    kind: PublicationReactionKind


class PublicationReactionCount(BaseModel):
    kind: PublicationReactionKind
    count: int


class PublicationReactionState(BaseModel):
    counts: list[PublicationReactionCount]
    own_kind: PublicationReactionKind | None
    can_react: bool


def _target(
    publication_id: UUID, viewer_id: UUID, audience: ColumnElement[bool]
) -> Select[UUID, str]:
    return (
        select(Publication.id, User.account_type)
        .select_from(Publication)
        .join(User, User.id == viewer_id)
        .where(
            Publication.id == publication_id,
            Publication.kind.in_(_SUPPORTED_KINDS),
            Publication.status == PostStatus.PUBLISHED,
            User.anonymized_at.is_(None),
            User.deletion_due_at.is_(None),
            ~active_account_block_exists(User.id),
            audience,
        )
    )


async def read_publication_reactions(
    session: AsyncSession,
    publication_id: UUID,
    viewer_id: UUID,
    *,
    audience: ColumnElement[bool],
) -> PublicationReactionState:
    """Project one visible publication and only its grouped counts/own choice."""
    target = _target(publication_id, viewer_id, audience).subquery()
    reaction = PublicationReaction
    rows = (
        await session.execute(
            select(
                target.c.account_type,
                reaction.kind,
                func.count(reaction.user_id),
                func.bool_or(reaction.user_id == viewer_id),
            )
            .select_from(target)
            .outerjoin(reaction, reaction.publication_id == target.c.id)
            .group_by(target.c.account_type, reaction.kind)
        )
    ).all()
    if not rows:
        raise ProblemError(NOT_FOUND)
    counts: dict[PublicationReactionKind, int] = {}
    own = None
    for _, kind, count, is_own in rows:
        if kind is not None:
            choice = PublicationReactionKind(kind)
            counts[choice] = count
            if is_own:
                own = choice
    return PublicationReactionState(
        counts=[
            PublicationReactionCount(kind=kind, count=counts[kind])
            for kind in PublicationReactionKind
            if kind in counts
        ],
        own_kind=own,
        can_react=rows[0][0] in _WRITER_ACCOUNTS,
    )


async def read_profiled_publication_reactions(
    session: AsyncSession,
    publication_id: UUID,
    viewer_id: UUID,
    *,
    audience: ColumnElement[bool],
) -> PublicationReactionState:
    state = await read_publication_reactions(
        session, publication_id, viewer_id, audience=audience
    )
    if state.can_react:
        viewer = await session.get(User, viewer_id, populate_existing=True)
        if viewer is None or not viewer.profile_complete:
            state.can_react = False
    return state


async def lock_publication_reactor(session: AsyncSession, actor_id: UUID) -> None:
    """Take the stable account-before-placement lock used by anonymization."""
    actor = await session.get(
        User, actor_id, with_for_update={"read": True}, populate_existing=True
    )
    if (
        actor is None
        or actor.anonymized_at is not None
        or actor.deletion_due_at is not None
        or actor.account_type not in _WRITER_ACCOUNTS
        or not actor.profile_complete
    ):
        raise ProblemError(FORBIDDEN)


async def require_publication_reaction_write(
    session: AsyncSession,
    publication_id: UUID,
    actor_id: UUID,
    *,
    audience: Callable[[], ColumnElement[bool]],
) -> None:
    # Waiting for the publication lock invalidates any older scope proof.
    target = _target(publication_id, actor_id, audience())
    if (
        await session.execute(target.with_for_update(of=Publication))
    ).one_or_none() is None:
        raise ProblemError(NOT_FOUND)
    authorized = (
        await session.execute(_target(publication_id, actor_id, audience()))
    ).one_or_none()
    if authorized is None:
        raise ProblemError(NOT_FOUND)
    if authorized[1] not in _WRITER_ACCOUNTS:
        raise ProblemError(FORBIDDEN)


async def set_publication_reaction(
    session: AsyncSession,
    publication_id: UUID,
    actor_id: UUID,
    *,
    audience: Callable[[], ColumnElement[bool]],
    kind: PublicationReactionKind | None,
) -> bool:
    """Set the actor's canonical desired state; report whether a row changed."""
    await require_publication_reaction_write(
        session, publication_id, actor_id, audience=audience
    )
    reaction = PublicationReaction
    if kind is None:
        changed = delete(reaction).where(
            reaction.publication_id == publication_id,
            reaction.user_id == actor_id,
        )
        return (
            await session.scalar(changed.returning(reaction.publication_id))
        ) is not None
    proposed = insert(reaction).values(
        publication_id=publication_id, user_id=actor_id, kind=kind.value
    )
    saved = proposed.on_conflict_do_update(
        index_elements=(reaction.publication_id, reaction.user_id),
        set_={"kind": proposed.excluded.kind},
        where=reaction.kind != proposed.excluded.kind,
    )
    return (await session.scalar(saved.returning(reaction.publication_id))) is not None


@on_account_anonymized
async def erase_publication_reactions(
    session: AsyncSession, event: AccountAnonymized
) -> None:
    await session.execute(
        delete(PublicationReaction).where(PublicationReaction.user_id == event.user_id)
    )
