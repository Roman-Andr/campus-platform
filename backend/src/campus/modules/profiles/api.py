"""The public profile page of a user (specification, 5.1.1, module 2,
items 2-4).

The page composes the other modules: the name and the account type label
(identity), the photo (files), the skills (identity), the rating and the
counters (reputation); the reviews are paged by ``/users/{id}/reviews``.
It never carries an e-mail address.

The dormitory, faculty and course follow the owner's ``details_policy``:

- ``students`` (default): every student sees them; an employee, a graduate
  or a former employee only after an accepted interaction with the owner;
- ``related``: only the other side of an accepted interaction.

The other side of an interaction is its participant for the listing author
and the author for the participant, once the author accepted it (the
interaction journal decides; a response that was never accepted does not
count). The owner always sees their own details.

A graduate or a former employee shows only the name, the type label, the
rating and the reviews, to everybody and whatever the settings.
"""

from typing import cast
from uuid import UUID

from fastapi import Request, Response
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Locale, Settings
from campus.core.db import LocalizedName
from campus.core.web import (
    CurrentUser,
    DbSession,
    Problem,
    ProblemError,
    api_router,
    request_locale,
)
from campus.core.web.problems import NOT_FOUND
from campus.modules.files import ProfilePhoto, profile_photo
from campus.modules.identity import (
    INACTIVE_ACCOUNT_TYPES,
    AccountKind,
    AreaProfileOutput,
    SkillsOutput,
    User,
    area_profile_output,
    blocked_between,
    user_skills,
)
from campus.modules.listings import shared_interaction
from campus.modules.reputation import (
    BadgeOutput,
    BadgeProgressOutput,
    ProfileReputationOutput,
    profile_badges,
    public_reputation,
)
from campus.modules.university import AccountType, City, Dormitory, Faculty

router = api_router(
    prefix="/users",
    tags=["Profile"],
    responses={
        401: {"model": Problem, "description": "Not signed in."},
        404: {"model": Problem, "description": "No such user."},
    },
)


class PlaceOutput(BaseModel):
    """A city, faculty or dormitory of the university reference data."""

    id: UUID
    name: str = Field(description="In the request language.")


class ProfileDetailsOutput(BaseModel):
    """Where the user studies and lives, shown by the privacy settings."""

    city: PlaceOutput
    faculty: PlaceOutput
    dormitory: PlaceOutput | None = Field(
        description="Empty when the user does not live in a dormitory."
    )
    course: int | None = Field(description="Year of study; employees have none.")


class PublicProfileOutput(AreaProfileOutput):
    """What another user sees on a profile page; never an e-mail address."""

    id: UUID
    first_name: str
    last_name: str
    account_type: AccountKind = Field(description="The type label of the account.")
    limited: bool = Field(
        description="A graduate or a former employee: only the name, the type"
        " label, the rating and the reviews are shown."
    )
    photo: ProfilePhoto | None = Field(
        description="Empty without a photo and on a limited profile."
    )
    skills: SkillsOutput | None = Field(description="Empty on a limited profile.")
    reputation: ProfileReputationOutput
    badges: list[BadgeOutput] = Field(default_factory=list)
    badge_progress: list[BadgeProgressOutput] = Field(
        default_factory=list, description="Only populated for the profile owner."
    )
    details: ProfileDetailsOutput | None = Field(
        description="Dormitory, faculty and course; empty when hidden by the"
        " privacy settings, not filled in yet or on a limited profile."
    )
    details_hidden: bool = Field(
        description="The details exist but the privacy settings hide them from"
        " the reader."
    )


def _place(place: LocalizedName, place_id: UUID, locale: Locale) -> PlaceOutput:
    return PlaceOutput(id=place_id, name=place.name_in(locale))


async def details_visible(session: AsyncSession, owner: User, reader: User) -> bool:
    """Whether ``reader`` may see the dormitory, faculty and course of
    ``owner``'s profile under its privacy setting."""
    if owner.id == reader.id:
        return True
    if owner.area_privacy == "students" and reader.account_type == (
        AccountType.STUDENT
    ):
        return True
    return await shared_interaction(session, owner.id, reader.id)


async def _details(
    session: AsyncSession, user: User, locale: Locale
) -> ProfileDetailsOutput | None:
    if user.city_id is None or user.faculty_id is None:
        return None
    city = await session.get(City, user.city_id)
    faculty = await session.get(Faculty, user.faculty_id)
    dormitory = (
        await session.get(Dormitory, user.dormitory_id) if user.dormitory_id else None
    )
    assert city is not None  # noqa: S101 - foreign key
    assert faculty is not None  # noqa: S101 - foreign key
    return ProfileDetailsOutput(
        city=_place(city, city.id, locale),
        faculty=_place(faculty, faculty.id, locale),
        dormitory=_place(dormitory, dormitory.id, locale) if dormitory else None,
        course=user.course,
    )


async def public_profile(
    session: AsyncSession,
    user_id: UUID,
    reader_id: UUID,
    settings: Settings,
    locale: Locale,
) -> PublicProfileOutput:
    """The profile of ``user_id`` as ``reader_id`` sees it; 404 if unknown."""
    user = await session.get(User, user_id)
    reader = await session.get(User, reader_id)
    if user is None or reader is None:
        raise ProblemError(NOT_FOUND)
    limited = (
        user.anonymized_at is not None or user.account_type in INACTIVE_ACCOUNT_TYPES
    )
    show_details = not limited and await details_visible(session, user, reader)
    areas = (
        await area_profile_output(session, user)
        if show_details
        else AreaProfileOutput()
    )
    first_name, last_name = user.display_names(locale)
    own = user.id == reader.id
    badges: list[BadgeOutput] = []
    badge_progress: list[BadgeProgressOutput] = []
    if user.anonymized_at is None and (
        own or (not limited and not await blocked_between(session, user.id, reader.id))
    ):
        badges, badge_progress = await profile_badges(
            session, user.id, settings, locale, own=own
        )
    return PublicProfileOutput(
        badges=badges,
        badge_progress=badge_progress,
        id=user.id,
        first_name=first_name,
        last_name=last_name,
        account_type=cast(AccountKind, user.account_type),
        limited=limited,
        photo=None if limited else await profile_photo(session, settings, user.id),
        skills=None if limited else await user_skills(session, user.id, locale),
        reputation=await public_reputation(session, user.id, settings),
        details=await _details(session, user, locale) if show_details else None,
        details_hidden=not limited and user.city_id is not None and not show_details,
        **areas.model_dump(),
    )


@router.get("/{user_id}")
async def get_public_profile(
    user_id: UUID,
    request: Request,
    response: Response,
    session: DbSession,
    principal: CurrentUser,
) -> PublicProfileOutput:
    """The public profile page of a user as the signed-in reader sees it.

    The reviews are paged by ``GET /users/{user_id}/reviews``. Names of
    places and skills are in the request language. The photo links are
    signed and expire, so the response is not cached.
    """
    locale = request_locale(request)
    response.headers["Content-Language"] = locale
    response.headers["Vary"] = "Accept-Language"
    response.headers["Cache-Control"] = "private, no-store"
    return await public_profile(
        session,
        user_id,
        principal.user_id,
        request.app.state.settings,
        locale,
    )
