"""Validate the object permission for tagging regular listings with a club."""

from uuid import UUID

from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.i18n import N_
from campus.core.web import ProblemError, ProblemType
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import FORBIDDEN
from campus.modules.publications.models import Page, PageEditor, PageKind

CONFLICT = ProblemType(
    "community_conflict",
    409,
    N_("The community action conflicts with its current state."),
)


async def require_club_editor(
    session: AsyncSession,
    page_id: UUID,
    actor_id: UUID,
) -> None:
    page = await session.get(
        Page, page_id, with_for_update=True, populate_existing=True
    )
    if page is None or page.deleted_at is not None or page.kind != PageKind.CLUB:
        raise ProblemError(NOT_FOUND)
    if page.frozen:
        raise ProblemError(CONFLICT)
    if (
        page.owner_id != actor_id
        and await session.get(PageEditor, (page_id, actor_id)) is None
    ):
        raise ProblemError(FORBIDDEN)
