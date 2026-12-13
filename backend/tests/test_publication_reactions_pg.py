"""Placement-core proof against a disposable migrated PostgreSQL database."""

from datetime import timedelta
from uuid import UUID

import pytest
from pydantic import SecretStr
from sqlalchemy import delete, func, select, update

from campus.core import clock
from campus.core.web import ProblemError
from campus.modules.account_deletion import anonymize_due_accounts
from campus.modules.identity import User
from campus.modules.publications import (
    Publication,
    PublicationReaction,
    PublicationReactionKind,
    read_publication_reactions,
    set_publication_reaction,
)
from tests.test_community_pages import club, post
from tests.test_listings import auth, borrower, owner, places
from tests.test_profile import Account
from tests.test_qr import user_id

__all__ = ["auth", "borrower", "owner", "places"]


async def test_shared_reactions_on_real_migrated_database(
    owner: Account, borrower: Account
) -> None:
    page = UUID(await club(owner))
    wrong_page = UUID(await club(owner))
    article = UUID((await post(owner, str(page)))["id"])
    db = owner.auth.db
    actor = user_id(owner)
    other = user_id(borrower)
    audience = Publication.page_id == page

    async def state(viewer: UUID) -> dict[str, object]:
        return (
            await read_publication_reactions(db, article, viewer, audience=audience)
        ).model_dump(mode="json")

    async def react(viewer: UUID, kind: PublicationReactionKind | None) -> bool:
        changed = await set_publication_reaction(
            db, article, viewer, audience=lambda: audience, kind=kind
        )
        await db.commit()
        return changed

    assert await state(actor) == {"counts": [], "own_kind": None, "can_react": True}
    with pytest.raises(ProblemError):
        await read_publication_reactions(
            db, article, other, audience=Publication.page_id == wrong_page
        )
    with pytest.raises(ProblemError):
        await set_publication_reaction(
            db,
            article,
            other,
            audience=lambda: Publication.page_id == wrong_page,
            kind=PublicationReactionKind.SAD,
        )
    await db.rollback()
    assert await react(actor, PublicationReactionKind.LIKE)
    assert not await react(actor, PublicationReactionKind.LIKE)
    assert await react(other, PublicationReactionKind.WOW)
    assert await react(actor, PublicationReactionKind.WOW)
    assert await state(actor) == {
        "counts": [{"kind": "wow", "count": 2}],
        "own_kind": "wow",
        "can_react": True,
    }
    assert await react(other, None)
    assert not await react(other, None)
    assert await state(other) == {
        "counts": [{"kind": "wow", "count": 1}],
        "own_kind": None,
        "can_react": True,
    }
    assert await react(other, PublicationReactionKind.LOVE)
    await db.execute(update(User).where(User.id == other).values(account_type="alumni"))
    await db.commit()
    readonly = await state(other)
    assert readonly["own_kind"] == "love"
    assert readonly["can_react"] is False
    with pytest.raises(ProblemError):
        await react(other, PublicationReactionKind.LIKE)
    await db.rollback()
    await db.execute(
        update(User)
        .where(User.id == other)
        .values(deletion_due_at=clock.now() - timedelta(seconds=1))
    )
    await db.commit()
    settings = owner.auth.settings.model_copy(
        update={
            "registration_guard_secret": SecretStr("synthetic-local-reaction-guard")
        }
    )
    assert (
        await anonymize_due_accounts(owner.auth.app.state.session_factory, settings)
        == 1
    )
    assert (await state(actor))["counts"] == [{"kind": "wow", "count": 1}]
    assert (
        await db.scalar(
            select(func.count())
            .select_from(PublicationReaction)
            .where(PublicationReaction.user_id == other)
        )
        == 0
    )
    await db.execute(delete(Publication).where(Publication.id == article))
    await db.commit()
    assert await db.scalar(select(func.count()).select_from(PublicationReaction)) == 0
