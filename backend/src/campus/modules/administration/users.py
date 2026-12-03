"""Administrative search and user card (specification, 5.1.1, module 10)."""

from typing import Annotated
from uuid import UUID

from fastapi import Depends, Query, Request, Response
from pydantic import BaseModel, Field

from campus.core.audit import record_action
from campus.core.web import (
    DbSession,
    Page,
    PageParams,
    PageQuery,
    Problem,
    api_router,
    request_locale,
)
from campus.modules.administration.roles import RoleAssignmentOut
from campus.modules.files import ProfilePhoto, profile_photo
from campus.modules.identity import (
    AdminIdentityProfile,
    AdminUserBlock,
    AdminUserFilters,
    AdminUserSummary,
    Permissions,
    Role,
    SkillsOutput,
    admin_identity_profile,
    admin_user_blocks,
    require_roles,
    search_admin_users,
    user_role_assignments,
    user_skills,
)
from campus.modules.listings import AdminUserInteraction, admin_user_interactions
from campus.modules.moderation import AdminUserComplaintCase, admin_user_complaint_cases

router = api_router(
    prefix="/users",
    tags=["Admin users"],
    dependencies=[Depends(require_roles(Role.ADMINISTRATOR))],
    responses={400: {"model": Problem, "description": "Invalid page cursor."}},
)


class AdminUserCard(BaseModel):
    profile: AdminIdentityProfile
    photo: ProfilePhoto | None
    skills: SkillsOutput
    roles: list[RoleAssignmentOut]
    interactions: Page[AdminUserInteraction]
    complaints: Page[AdminUserComplaintCase]
    blocks: Page[AdminUserBlock]


class AdminUserCardCursors(BaseModel):
    complaints_cursor: str | None = Field(
        default=None, description="Next-page cursor from complaints."
    )
    blocks_cursor: str | None = Field(
        default=None, description="Next-page cursor from blocks."
    )


@router.get("")
async def admin_search_users(  # noqa: PLR0913, PLR0917 - request dependencies
    request: Request,
    response: Response,
    session: DbSession,
    permissions: Permissions,
    page: PageQuery,
    filters: Annotated[AdminUserFilters, Query()],
) -> Page[AdminUserSummary]:
    """Search by allowed profile fields, newest user IDs first."""
    entries = await search_admin_users(
        session, page, filters, request.app.state.settings
    )
    await record_action(
        session,
        actor_id=permissions.user_id,
        action="administration.user.search",
        object_type="user",
    )
    response.headers["Cache-Control"] = "private, no-store"
    return entries


@router.get(
    "/{user_id}", responses={404: {"model": Problem, "description": "No such user."}}
)
async def admin_get_user_card(  # noqa: PLR0913, PLR0917 - request dependencies
    user_id: UUID,
    request: Request,
    response: Response,
    session: DbSession,
    permissions: Permissions,
    page: PageQuery,
    cursors: Annotated[AdminUserCardCursors, Query()],
) -> AdminUserCard:
    """View a profile and its history. Each history has an independent cursor.

    The cursor parameter advances interactions. The named cursors advance
    complaints and blocks. Complaint case IDs refer to the separately
    authorized complaint case API.
    """
    settings = request.app.state.settings
    profile = await admin_identity_profile(session, user_id)
    roles = await user_role_assignments(session, user_id)
    card = AdminUserCard(
        profile=profile,
        photo=await profile_photo(session, settings, user_id),
        skills=await user_skills(session, user_id, request_locale(request)),
        roles=[RoleAssignmentOut.model_validate(role) for role in roles],
        interactions=await admin_user_interactions(session, user_id, page, settings),
        complaints=await admin_user_complaint_cases(
            session, user_id, PageParams(page.size, cursors.complaints_cursor), settings
        ),
        blocks=await admin_user_blocks(
            session, user_id, PageParams(page.size, cursors.blocks_cursor), settings
        ),
    )
    await record_action(
        session,
        actor_id=permissions.user_id,
        action="administration.user.view",
        object_type="user",
        object_id=user_id,
        participant_ids=(user_id,),
    )
    response.headers["Cache-Control"] = "private, no-store"
    return card
