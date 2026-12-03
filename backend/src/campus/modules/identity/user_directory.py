"""Allowlisted identity data for the administrator user directory."""

from contextlib import suppress
from uuid import UUID

from pydantic import BaseModel, Field
from sqlalchemy import func, or_, select
from sqlalchemy.engine import Row
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import Bundle

from campus.core.config import Settings
from campus.core.web import Page, PageParams, ProblemError, paginate
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity.models import User, UserEmail
from campus.modules.identity.profile import (
    AccountKind,
    AreaProfileOutput,
    area_profile_output,
)
from campus.modules.identity.roles import Role, RoleAssignment


class AdminUserSummary(BaseModel):
    id: UUID
    first_name: str
    last_name: str
    account_type: AccountKind
    email: str | None = Field(description="Current verified primary address, if any.")
    city_id: UUID | None
    dormitory_id: UUID | None
    faculty_id: UUID | None


class AdminIdentityProfile(AdminUserSummary, AreaProfileOutput):
    profile_complete: bool


class AdminUserFilters(BaseModel):
    q: str = Field(
        default="",
        max_length=320,
        pattern=r"^[^\x00]*$",
        description="Name substring, exact primary email or exact user ID."
        " Name and email matching are case-insensitive.",
    )
    account_type: AccountKind | None = None
    role: Role | None = None
    city_id: UUID | None = None
    dormitory_id: UUID | None = None
    faculty_id: UUID | None = None


# Match only the current address and require it to still be verified. An
# anonymized account retains its ID but loses its verified address records.
_primary_email = (
    select(UserEmail.email)
    .where(UserEmail.user_id == User.id, UserEmail.email == User.email)
    .scalar_subquery()
)


async def search_admin_users(
    session: AsyncSession,
    page: PageParams,
    filters: AdminUserFilters,
    settings: Settings,
) -> Page[AdminUserSummary]:
    summary: Bundle[Row[object]] = Bundle(
        "user_summary",
        User.id,
        User.first_name,
        User.last_name,
        User.account_type,
        _primary_email.label("email"),
        User.city_id,
        User.dormitory_id,
        User.faculty_id,
    )
    query = select(summary).select_from(User).order_by(User.id.desc())
    for column, value in (
        (User.account_type, filters.account_type),
        (User.city_id, filters.city_id),
        (User.dormitory_id, filters.dormitory_id),
        (User.faculty_id, filters.faculty_id),
    ):
        if value is not None:
            query = query.where(column == value)
    if filters.role is not None:
        query = query.where(
            select(RoleAssignment.id)
            .where(
                RoleAssignment.user_id == User.id, RoleAssignment.role == filters.role
            )
            .exists()
        )
    search = filters.q.strip()
    if search:
        matching = [
            func.concat_ws(" ", User.first_name, User.last_name).icontains(
                search, autoescape=True
            ),
            func.concat_ws(" ", User.last_name, User.first_name).icontains(
                search, autoescape=True
            ),
            _primary_email == search.lower(),
        ]
        with suppress(ValueError):
            matching.append(User.id == UUID(search))
        query = query.where(or_(*matching))
    context = filters.model_copy(update={"q": search}).model_dump_json()
    return await paginate(
        session, query, page, AdminUserSummary, settings=settings, context=context
    )


async def admin_identity_profile(
    session: AsyncSession, user_id: UUID
) -> AdminIdentityProfile:
    row = (
        await session.execute(select(User, _primary_email).where(User.id == user_id))
    ).one_or_none()
    if row is None:
        raise ProblemError(NOT_FOUND)
    user, email = row
    profile = AdminUserSummary.model_validate(user, from_attributes=True)
    return AdminIdentityProfile.model_validate(
        {
            **profile.model_dump(),
            **(await area_profile_output(session, user)).model_dump(),
            "email": email,
            "profile_complete": user.profile_complete,
        }
    )
