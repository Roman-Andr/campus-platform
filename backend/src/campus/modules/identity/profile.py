"""The signed-in user's own account and profile (specification, 5.1.1,
module 2, item 1), and the name change (module 1, item 2).

The profile is filled in after the first sign-in: campus city, faculty and
course from the university reference data, and a dormitory or none ("does
not live in a dormitory"). The dormitory and the faculty must be of the
chosen city. Employees have no course. Publishing and responding require a
filled profile: their endpoints take :data:`ProfiledUser` instead of
``CurrentUser``.

The name may change at most once per ``name_change_interval`` (90 days by
default); every change is appended to the name history, which the database
keeps immutable.
"""

from datetime import datetime
from typing import Annotated, Literal, NamedTuple, cast
from uuid import UUID

from fastapi import Depends, Request, Response
from pydantic import BaseModel, ConfigDict, Field, field_validator
from pydantic_core import PydanticCustomError
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Locale, Settings
from campus.core.i18n import N_, translate
from campus.core.web import (
    DbSession,
    FieldError,
    Page,
    PageQuery,
    Principal,
    Problem,
    ProblemError,
    ProblemType,
    api_router,
    paginate,
    request_locale,
    sort_by,
)
from campus.core.web.auth import CurrentUser
from campus.core.web.datetimes import Instant
from campus.core.web.problems import NOT_FOUND, VALIDATION_FAILED
from campus.modules.identity.affiliations import (
    AffiliationState,
    AreaKind,
    lock_affiliation_user,
    replace_affiliation_claims,
    user_affiliations,
)
from campus.modules.identity.annual_status import confirmation_deadline
from campus.modules.identity.consents import cross_border_allowed
from campus.modules.identity.models import Block, NameChange, TelegramLink, User
from campus.modules.identity.privacy import serialize_contact_pair
from campus.modules.identity.roles import FORBIDDEN, RoleOutput, user_roles
from campus.modules.identity.telegram import (
    TelegramLaunchInput,
    TelegramLinkStatus,
    link_telegram,
    telegram_enabled,
    unlink_telegram,
    validate_telegram_launch,
)
from campus.modules.university import AccountType, City, Dormitory, Faculty

AccountKind = Literal["student", "employee", "alumni", "former_employee"]
"""The account type a profile is labelled with."""
DetailsPolicy = Literal["students", "related"]
"""Who sees the dormitory, faculty and course of a public profile."""

PROFILE_INCOMPLETE = ProblemType(
    "profile_incomplete",
    403,
    N_("Profile incomplete"),
    N_("Fill in your profile first: campus city, faculty and course."),
)
BLOCK_SELF = ProblemType(
    "block_self",
    422,
    N_("You cannot block yourself."),
)
NAME_CHANGE_TOO_SOON = ProblemType(
    "name_change_too_soon",
    409,
    N_("Name changed recently"),
    N_("The name can be changed once in {days} days; see available_at."),
)
CITY_NOT_FOUND = N_("No such campus city.")
NOT_OF_CITY = N_("Must be one of the chosen city.")
COURSE_REQUIRED = N_("Students must give their course.")
COURSE_TOO_HIGH = N_("Must be at most {max}.")
COURSE_NOT_ALLOWED = N_("Employees have no course.")

router = api_router(
    prefix="/me",
    tags=["Profile"],
    responses={401: {"model": Problem, "description": "Not signed in."}},
)
privacy_router = api_router(
    prefix="/users/{user_id}/privacy",
    tags=["Profile"],
    responses={
        401: {"model": Problem, "description": "Not signed in."},
        403: {"model": Problem, "description": "Not the owner of the settings."},
    },
)


class AreaProfileOutput(BaseModel):
    dormitory_id: UUID | None = Field(
        default=None, description="Empty when there is no visible dormitory."
    )
    faculty_id: UUID | None = None
    dormitory_affiliation: AffiliationState | None = None
    faculty_affiliation: AffiliationState | None = None
    course: int | None = Field(default=None, description="Year of study.")


class AnnualStatusConfirmation(BaseModel):
    deadline: Instant = Field(description="Exclusive end of the confirmation window.")
    timezone: str = Field(description="IANA zone of the confirmation window.")


class UserOutput(BaseModel):
    """The user's account and profile."""

    model_config = ConfigDict(from_attributes=True)
    cross_border_transfer_allowed: bool = False
    roles: tuple[RoleOutput, ...]
    id: UUID
    email: str
    first_name: str
    last_name: str
    account_type: AccountKind
    city_id: UUID | None = Field(description="Campus city; empty until filled in.")
    city_timezone: str | None
    dormitory_id: UUID | None = Field(
        description="Empty when the user does not live in a dormitory."
    )
    faculty_id: UUID | None
    course: int | None = Field(description="Year of study; employees have none.")
    dormitory_affiliation: AffiliationState | None = None
    faculty_affiliation: AffiliationState | None = None
    annual_status_confirmation: AnnualStatusConfirmation | None = Field(
        default=None, description="The open window if corporate email proof is due."
    )
    profile_complete: bool = Field(
        description="Whether the profile is filled in; publishing and responding"
        " need it."
    )
    name_change_available_at: Instant | None = Field(
        description="When the name may change next; empty: now."
    )
    message_policy: Literal["all", "related"] = Field(
        default="all",
        description="Who may start a personal dialog: everybody or only"
        " users with a permitted listing or interaction relation.",
    )
    details_policy: DetailsPolicy = Field(
        default="students",
        description="Who sees the dormitory, faculty and course on the public"
        " profile: every student, or only the other side of an accepted"
        " interaction.",
    )


def check_name(value: str) -> str:
    """A real first or last name: letters, spaces, hyphens, apostrophes."""
    value = value.strip()
    if (
        not value
        or not any(c.isalpha() for c in value)
        or not all(c.isalpha() or c in " -'\u2019" for c in value)
    ):
        raise PydanticCustomError("string_pattern_mismatch", "Has an invalid format.")
    return value


class NameInput(BaseModel):
    """The new real name."""

    model_config = ConfigDict(extra="forbid")
    first_name: str = Field(min_length=1, max_length=100)
    last_name: str = Field(min_length=1, max_length=100)

    @field_validator("first_name", "last_name")
    @classmethod
    def validate_name(cls, value: str) -> str:
        return check_name(value)


class ProfileInput(BaseModel):
    """The whole profile; omitted fields are not kept."""

    model_config = ConfigDict(extra="forbid")
    city_id: UUID
    dormitory_id: UUID | None = Field(
        default=None, description="Empty: does not live in a dormitory."
    )
    faculty_id: UUID
    course: int | None = Field(
        default=None,
        ge=1,
        description="Year of study: required for students, absent for employees.",
    )


def _error(
    locale: Locale, field: str, code: str, message: str, **params: object
) -> FieldError:
    return FieldError(
        detail=translate(message, locale, **params), code=code, pointer=f"#/{field}"
    )


class ProfilePlaces(NamedTuple):
    city: City
    faculty: Faculty | None
    dormitory: Dormitory | None


async def load_profile_places(
    session: AsyncSession,
    *,
    city_id: UUID,
    faculty_id: UUID,
    dormitory_id: UUID | None,
) -> ProfilePlaces | None:
    """Load a city and only its matching faculty and optional dormitory."""
    row = (
        await session.execute(
            select(City, Faculty, Dormitory)
            .outerjoin(
                Faculty, (Faculty.city_id == City.id) & (Faculty.id == faculty_id)
            )
            .outerjoin(
                Dormitory,
                (Dormitory.city_id == City.id) & (Dormitory.id == dormitory_id),
            )
            .where(City.id == city_id)
        )
    ).one_or_none()
    return ProfilePlaces(*row) if row else None


def _check(
    places: ProfilePlaces | None, data: ProfileInput, user: User, request: Request
) -> list[FieldError]:
    """Field errors of ``data`` against the reference data and the account."""
    locale = request_locale(request)
    settings: Settings = request.app.state.settings
    errors: list[FieldError] = []
    if places is None:
        errors.append(_error(locale, "city_id", "not_found", CITY_NOT_FOUND))
    else:
        if data.dormitory_id is not None and places.dormitory is None:
            errors.append(_error(locale, "dormitory_id", "not_of_city", NOT_OF_CITY))
        if places.faculty is None:
            errors.append(_error(locale, "faculty_id", "not_of_city", NOT_OF_CITY))
    if user.account_type in (AccountType.EMPLOYEE, "former_employee"):
        if data.course is not None:
            errors.append(_error(locale, "course", "not_allowed", COURSE_NOT_ALLOWED))
    elif data.course is None and user.account_type == AccountType.STUDENT:
        errors.append(_error(locale, "course", "missing", COURSE_REQUIRED))
    elif data.course is not None and data.course > settings.profile_max_course:
        errors.append(
            _error(
                locale,
                "course",
                "less_than_equal",
                COURSE_TOO_HIGH,
                max=settings.profile_max_course,
            )
        )
    return errors


async def _user(session: DbSession, principal: Principal) -> User:
    user = await session.get(User, principal.user_id)
    # A session outlives no user: users are not deleted yet.
    assert user is not None  # noqa: S101
    return user


async def name_change_available_at(
    session: AsyncSession, user_id: UUID, settings: Settings
) -> datetime | None:
    """When the user may change the name next; ``None`` if now."""
    last = await session.scalar(
        select(NameChange.created_at)
        .where(NameChange.user_id == user_id)
        .order_by(NameChange.created_at.desc())
        .limit(1)
    )
    if last is None or last + settings.name_change_interval <= clock.now():
        return None
    return last + settings.name_change_interval


async def user_output(
    session: AsyncSession, user: User, settings: Settings, *, city: City | None = None
) -> UserOutput:
    if city is None and user.city_id is not None:
        city = await session.get(City, user.city_id)
    timezone = city.timezone if city else settings.notification_default_timezone
    deadline = confirmation_deadline(user, settings, timezone)
    return UserOutput.model_validate(
        {
            **{
                name: getattr(user, name)
                for name in UserOutput.model_fields
                if name
                not in {
                    "roles",
                    "annual_status_confirmation",
                    "cross_border_transfer_allowed",
                    "city_timezone",
                    "name_change_available_at",
                    "details_policy",
                    *AreaProfileOutput.model_fields,
                }
            },
            "name_change_available_at": await name_change_available_at(
                session, user.id, settings
            ),
            "city_timezone": city.timezone if city else None,
            "annual_status_confirmation": (
                AnnualStatusConfirmation(deadline=deadline, timezone=timezone)
                if deadline is not None
                else None
            ),
            "details_policy": user.area_privacy,
            **(await area_profile_output(session, user)).model_dump(),
            "roles": await user_roles(session, user.id),
            "cross_border_transfer_allowed": await cross_border_allowed(
                session, user.id
            ),
        }
    )


async def area_profile_output(session: AsyncSession, user: User) -> AreaProfileOutput:
    states = {
        row.kind: row.effective_state()
        for row in await user_affiliations(session, user.id)
        if (row.dormitory_id is not None and row.dormitory_id == user.dormitory_id)
        or (row.faculty_id is not None and row.faculty_id == user.faculty_id)
    }
    return AreaProfileOutput(
        dormitory_id=user.dormitory_id,
        faculty_id=user.faculty_id,
        course=user.course,
        dormitory_affiliation=states.get(AreaKind.DORMITORY),
        faculty_affiliation=states.get(AreaKind.FACULTY),
    )


@router.get("")
async def get_me(
    request: Request, session: DbSession, principal: CurrentUser
) -> UserOutput:
    """The signed-in user's account and profile."""
    return await user_output(
        session, await _user(session, principal), request.app.state.settings
    )


@router.put("/profile", responses={422: {"model": Problem}})
async def update_profile(
    data: ProfileInput, request: Request, session: DbSession, principal: CurrentUser
) -> UserOutput:
    """Fill in or change the profile; the dormitory and the faculty must be of
    the city (``validation_failed`` with ``not_of_city`` otherwise)."""
    user = await lock_affiliation_user(session, principal.user_id)
    places = await load_profile_places(
        session,
        city_id=data.city_id,
        faculty_id=data.faculty_id,
        dormitory_id=data.dormitory_id,
    )
    errors = _check(places, data, user, request)
    if errors:
        raise ProblemError(VALIDATION_FAILED, errors=errors)
    assert places is not None  # noqa: S101 - validated above
    await replace_affiliation_claims(
        session,
        user,
        {AreaKind.DORMITORY: data.dormitory_id, AreaKind.FACULTY: data.faculty_id},
    )
    user.city_id = data.city_id
    user.dormitory_id = data.dormitory_id
    user.faculty_id = data.faculty_id
    user.course = data.course
    await session.flush()
    return await user_output(
        session, user, request.app.state.settings, city=places.city
    )


@router.put("/name", responses={409: {"model": Problem}, 422: {"model": Problem}})
async def change_name(
    data: NameInput, request: Request, session: DbSession, principal: CurrentUser
) -> UserOutput:
    """Change the real name; it is recorded in the name history.

    A change sooner than ``name_change_interval`` after the previous one
    answers ``409 name_change_too_soon`` with ``available_at``. Giving the
    current name changes nothing."""
    settings: Settings = request.app.state.settings
    user = await session.get(User, principal.user_id, with_for_update=True)
    assert user is not None  # noqa: S101 - see _user
    if (data.first_name, data.last_name) != (user.first_name, user.last_name):
        available_at = await name_change_available_at(session, user.id, settings)
        if available_at is not None:
            raise ProblemError(
                NAME_CHANGE_TOO_SOON,
                available_at=available_at,
                days=settings.name_change_interval.days,
            )
        session.add(
            NameChange(
                user_id=user.id,
                old_first_name=user.first_name,
                old_last_name=user.last_name,
                new_first_name=data.first_name,
                new_last_name=data.last_name,
            )
        )
        user.first_name, user.last_name = data.first_name, data.last_name
        await session.flush()
    return await user_output(session, user, settings)


async def profiled_user(session: DbSession, principal: CurrentUser) -> Principal:
    """The signed-in user, if their profile is filled in."""
    if not (await _user(session, principal)).profile_complete:
        raise ProblemError(PROFILE_INCOMPLETE)
    return principal


ProfiledUser = Annotated[Principal, Depends(profiled_user)]
"""A signed-in user with a filled profile; required to publish and respond.

Answers ``403 profile_incomplete`` otherwise."""


class MessagePolicyInput(BaseModel):
    """The new incoming personal message policy."""

    model_config = ConfigDict(extra="forbid")
    policy: Literal["all", "related"]


class MessagePolicyOutput(BaseModel):
    policy: Literal["all", "related"]


class BlockInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    user_id: UUID


class BlockedUserOutput(BaseModel):
    id: UUID
    first_name: str
    last_name: str
    account_type: AccountKind
    blocked_at: Instant


class BlockRow(BaseModel):
    """A block row as paginated; the user fields are loaded separately."""

    model_config = ConfigDict(from_attributes=True)
    blocked_id: UUID
    created_at: datetime


@router.get("/message-policy")
async def get_message_policy(
    session: DbSession, principal: CurrentUser
) -> MessagePolicyOutput:
    """The signed-in user's incoming personal message policy."""
    user = await _user(session, principal)
    return MessagePolicyOutput(
        policy=cast(Literal["all", "related"], user.message_policy)
    )


@router.put("/message-policy")
async def update_message_policy(
    data: MessagePolicyInput, session: DbSession, principal: CurrentUser
) -> MessagePolicyOutput:
    """Change who may start a personal dialog with the signed-in user.

    Only the owner can change it; there is no user id in the path or body.
    """
    user = await session.get(User, principal.user_id, with_for_update=True)
    assert user is not None  # noqa: S101 - see _user
    user.message_policy = data.policy
    await session.flush()
    return MessagePolicyOutput(policy=user.message_policy)


def blocked_user_output(user: User, blocked_at: datetime) -> BlockedUserOutput:
    return BlockedUserOutput(
        id=user.id,
        first_name=user.first_name,
        last_name=user.last_name,
        account_type=cast(AccountKind, user.account_type),
        blocked_at=blocked_at,
    )


@router.get("/blocks")
async def list_blocks(
    request: Request,
    session: DbSession,
    principal: CurrentUser,
    page: PageQuery,
) -> Page[BlockedUserOutput]:
    """The owner's blacklist, newest first; only the owner can read it."""
    query = sort_by(
        select(Block).where(Block.blocker_id == principal.user_id),
        "-created_at",
        {"created_at": Block.created_at},
        Block.blocked_id,
    )
    rows = await paginate(
        session,
        query,
        page,
        BlockRow,
        settings=request.app.state.settings,
        context=f"blocks:{principal.user_id}",
    )
    users = {
        user.id: user
        for user in await session.scalars(
            select(User).where(User.id.in_([row.blocked_id for row in rows.items]))
        )
    }
    items = [
        blocked_user_output(users[row.blocked_id], row.created_at)
        for row in rows.items
        if row.blocked_id in users
    ]
    return Page[BlockedUserOutput](items=items, next_page=rows.next_page)


@router.post(
    "/blocks",
    status_code=201,
    responses={
        200: {
            "model": BlockedUserOutput,
            "description": "The user was already blocked; the stored block is"
            " returned.",
        }
    },
)
async def block_user(
    data: BlockInput,
    session: DbSession,
    principal: CurrentUser,
    response: Response,
) -> BlockedUserOutput:
    """Block a user; repeating the same command returns the stored block.

    A block is personal and owner-scoped. It does not cancel an interaction
    that has already started; it only refuses new personal messages and
    responses in both directions.
    """
    if data.user_id == principal.user_id:
        raise ProblemError(BLOCK_SELF)
    target = await session.get(User, data.user_id)
    if target is None:
        raise ProblemError(NOT_FOUND)
    await serialize_contact_pair(session, principal.user_id, target.id)
    block = await session.get(Block, (principal.user_id, target.id))
    if block is not None:
        response.status_code = 200
        return blocked_user_output(target, block.created_at)
    block = Block(blocker_id=principal.user_id, blocked_id=target.id)
    session.add(block)
    await session.flush()
    return blocked_user_output(target, block.created_at)


@router.delete("/blocks/{blocked_id}", status_code=204)
async def unblock_user(
    blocked_id: UUID, session: DbSession, principal: CurrentUser
) -> None:
    """Remove a block; absent blocks and repeats are no-ops."""
    if blocked_id == principal.user_id:
        return
    await serialize_contact_pair(session, principal.user_id, blocked_id)
    block = await session.get(Block, (principal.user_id, blocked_id))
    if block is not None:
        await session.delete(block)


class AreaPrivacy(BaseModel):
    model_config = ConfigDict(extra="forbid")
    policy: Literal["students", "related"]


@router.get("/area-privacy")
async def get_area_privacy(session: DbSession, principal: CurrentUser) -> AreaPrivacy:
    """Return who may see the owner's dormitory, faculty and course."""
    user = await _user(session, principal)
    return AreaPrivacy(policy=cast(Literal["students", "related"], user.area_privacy))


@router.put("/area-privacy")
async def update_area_privacy(
    data: AreaPrivacy, session: DbSession, principal: CurrentUser
) -> AreaPrivacy:
    """Change who may see both the area values and their affiliation states."""
    user = await lock_affiliation_user(session, principal.user_id)
    user.area_privacy = data.policy
    return data


class PrivacyInput(BaseModel):
    """The new profile privacy settings."""

    model_config = ConfigDict(extra="forbid")
    details_policy: DetailsPolicy = Field(
        description="``students``: every student sees the dormitory, faculty and"
        " course; employees and graduates see them only after an accepted"
        " interaction. ``related``: only the other side of an accepted"
        " interaction sees them."
    )


class PrivacyOutput(BaseModel):
    details_policy: DetailsPolicy


def _owner(user_id: UUID, principal: Principal) -> None:
    """Only the user changes or reads their privacy settings; a moderator or
    an administrator is refused too. Unknown ids answer the same 403, so the
    check reveals nothing about other accounts."""
    if user_id != principal.user_id:
        raise ProblemError(FORBIDDEN)


@privacy_router.get("")
async def get_privacy(
    user_id: UUID, session: DbSession, principal: CurrentUser
) -> PrivacyOutput:
    """The profile privacy settings; only their owner reads them."""
    _owner(user_id, principal)
    user = await _user(session, principal)
    return PrivacyOutput(details_policy=cast(DetailsPolicy, user.area_privacy))


@privacy_router.put("", responses={422: {"model": Problem}})
async def update_privacy(
    user_id: UUID, data: PrivacyInput, session: DbSession, principal: CurrentUser
) -> PrivacyOutput:
    """Change who sees the dormitory, faculty and course on the public
    profile. Only the owner may: any other user answers ``403 forbidden``."""
    _owner(user_id, principal)
    user = await lock_affiliation_user(session, principal.user_id)
    user.area_privacy = data.details_policy
    await session.flush()
    return PrivacyOutput(details_policy=data.details_policy)


@router.get("/telegram")
async def get_telegram_link(
    request: Request, session: DbSession, principal: CurrentUser
) -> TelegramLinkStatus:
    """Show whether the signed-in account has enabled Telegram sign-in."""
    link = await session.get(TelegramLink, principal.user_id)
    return TelegramLinkStatus(
        enabled=telegram_enabled(request.app.state.settings),
        linked=link is not None and link.mini_app_linked,
    )


@router.put(
    "/telegram",
    status_code=204,
    responses={
        409: {"model": Problem, "description": "Launch used or link already claimed."},
        503: {"model": Problem, "description": "Telegram sign-in is disabled."},
    },
)
async def create_telegram_link(
    data: TelegramLaunchInput,
    request: Request,
    session: DbSession,
    principal: CurrentUser,
) -> Response:
    """Link the signed Telegram identity to the current Campus account."""
    launch = validate_telegram_launch(data.init_data, request.app.state.settings)
    await lock_affiliation_user(session, principal.user_id)
    await link_telegram(session, principal.user_id, launch)
    return Response(status_code=204)


@router.delete("/telegram", status_code=204)
async def delete_telegram_link(session: DbSession, principal: CurrentUser) -> Response:
    """Remove the current account's Telegram sign-in method."""
    await lock_affiliation_user(session, principal.user_id)
    await unlink_telegram(session, principal.user_id)
    return Response(status_code=204)
