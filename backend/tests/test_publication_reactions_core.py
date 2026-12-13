"""Synthetic, placement-independent publication reaction core checks."""

from unittest.mock import AsyncMock, Mock
from uuid import uuid4

import pytest
from sqlalchemy import Delete, Insert, false, true
from sqlalchemy.engine import make_url
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.web import ProblemError
from campus.modules.publications import (
    PublicationReactionKind,
    read_publication_reactions,
    set_publication_reaction,
)


@pytest.mark.asyncio
async def test_scoped_counts_have_only_grouped_counts_own_and_permission() -> None:
    db = AsyncMock(spec=AsyncSession)
    result = Mock()
    db.execute.return_value = result
    result.all.return_value = [
        ("graduate", "wow", 2, False),
        ("graduate", "like", 1, True),
    ]
    state = await read_publication_reactions(db, uuid4(), uuid4(), audience=true())
    assert state.model_dump(mode="json") == {
        "counts": [{"kind": "like", "count": 1}, {"kind": "wow", "count": 2}],
        "own_kind": "like",
        "can_react": False,
    }


@pytest.mark.asyncio
async def test_empty_visible_is_distinguished_from_revoked_scope() -> None:
    db = AsyncMock(spec=AsyncSession)
    result = Mock()
    db.execute.return_value = result
    result.all.return_value = [("student", None, 0, None)]
    state = await read_publication_reactions(db, uuid4(), uuid4(), audience=true())
    assert state.own_kind is None
    assert state.can_react
    assert not state.counts

    result.all.return_value = []
    with pytest.raises(ProblemError):
        await read_publication_reactions(db, uuid4(), uuid4(), audience=false())


@pytest.mark.asyncio
@pytest.mark.parametrize("after_lock", [None, (None, "graduate")])
async def test_fresh_scope_or_role_denial_never_changes_a_reaction(
    after_lock: tuple[None, str] | None,
) -> None:
    db = AsyncMock(spec=AsyncSession)
    locked = Mock()
    locked.one_or_none.return_value = (None, "student")
    fresh = Mock()
    fresh.one_or_none.return_value = after_lock
    db.execute.side_effect = [locked, fresh]
    audience = Mock(side_effect=[true(), false()])
    with pytest.raises(ProblemError):
        await set_publication_reaction(
            db, uuid4(), uuid4(), audience=audience, kind=PublicationReactionKind.LOVE
        )
    assert audience.call_count == 2
    assert db.execute.await_count == 2
    db.scalar.assert_not_awaited()


@pytest.mark.asyncio
async def test_desired_state_updates_only_the_actor_and_same_value_is_noop() -> None:
    db = AsyncMock(spec=AsyncSession)
    post, actor = uuid4(), uuid4()
    result = Mock()
    result.one_or_none.return_value = (post, "student")
    db.execute.return_value = result
    db.scalar.side_effect = [post, None, post, None]
    for kind in (PublicationReactionKind.SAD, None):
        assert await set_publication_reaction(db, post, actor, audience=true, kind=kind)
        assert not await set_publication_reaction(
            db, post, actor, audience=true, kind=kind
        )

    insert_statement = db.scalar.await_args_list[0].args[0]
    delete_statement = db.scalar.await_args_list[2].args[0]
    assert isinstance(insert_statement, Insert)
    assert isinstance(delete_statement, Delete)
    dialect = make_url("postgresql://").get_dialect()()
    insert_sql = str(insert_statement.compile(dialect=dialect))
    assert "ON CONFLICT (publication_id, user_id) DO UPDATE" in insert_sql
    assert "publication_reaction.kind != excluded.kind" in insert_sql
    removal = delete_statement.compile(dialect=dialect)
    assert set(removal.params.values()) == {post, actor}
    assert "AND publication_reaction.user_id" in str(removal)
