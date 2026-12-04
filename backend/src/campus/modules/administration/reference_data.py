"""Panel writes for the existing bilingual reference tables."""

from enum import StrEnum
from typing import Annotated, Any, Literal, cast
from uuid import UUID

from fastapi import Depends, Query, Response
from pydantic import (
    AfterValidator,
    BaseModel,
    ConfigDict,
    Field,
    StringConstraints,
    field_validator,
)
from pydantic_core import PydanticCustomError
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError

from campus.core.audit import record_action
from campus.core.db import NAME_MAX_LENGTH
from campus.core.i18n import N_
from campus.core.web import DbSession, Problem, ProblemError, ProblemType, api_router
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import Permissions, Role, SkillTag, require_roles
from campus.modules.listings import FOOD_CATEGORY_ID, Category
from campus.modules.university import (
    CODE_MAX_LENGTH,
    CODE_PATTERN,
    DOMAIN_MAX_LENGTH,
    DOMAIN_PATTERN,
    TIMEZONE_MAX_LENGTH,
    AccountType,
    City,
    Dormitory,
    EmailDomain,
    Faculty,
    InvalidTimezoneError,
    check_timezone,
)


class ReferenceKind(StrEnum):
    CITIES = "cities"
    DORMITORIES = "dormitories"
    FACULTIES = "faculties"
    EMAIL_DOMAINS = "email-domains"
    CATEGORIES = "categories"
    SKILL_TAGS = "skill-tags"


type ReferenceRow = City | Dormitory | Faculty | EmailDomain | Category | SkillTag

MODELS: dict[ReferenceKind, type[ReferenceRow]] = {
    ReferenceKind.CITIES: City,
    ReferenceKind.DORMITORIES: Dormitory,
    ReferenceKind.FACULTIES: Faculty,
    ReferenceKind.EMAIL_DOMAINS: EmailDomain,
    ReferenceKind.CATEGORIES: Category,
    ReferenceKind.SKILL_TAGS: SkillTag,
}
DUPLICATE = ProblemType(
    "reference_duplicate", 409, N_("A reference entry already has this code or domain")
)
IN_USE = ProblemType(
    "reference_in_use",
    409,
    N_("Reference entry is in use"),
    N_("Remove or replace its references before deleting this entry."),
)
STALE = ProblemType(
    "reference_stale",
    409,
    N_("Reference entry has changed"),
    N_("Reload the entry before making further changes."),
)
CITY_UNKNOWN = ProblemType(
    "reference_city_unknown", 422, N_("The selected campus city does not exist")
)
CITY_FIXED = ProblemType(
    "reference_city_fixed",
    409,
    N_("A dormitory or faculty cannot change its campus city"),
    N_("Create a separate entry in the destination city."),
)
DOMAIN_FIXED = ProblemType(
    "reference_domain_fixed",
    409,
    N_("An email domain's host and account type are fixed"),
    N_("Retire this entry and use a separate host for new accounts."),
)
KIND_MISMATCH = ProblemType(
    "reference_kind_mismatch", 422, N_("The request body must match the reference kind")
)
CONFLICT: dict[int | str, dict[str, Any]] = {
    409: {"model": Problem, "description": "Duplicate, stale version or entry in use."}
}
MISSING: dict[int | str, dict[str, Any]] = {
    404: {"model": Problem, "description": "Reference entry not found."}
}
router = api_router(
    prefix="/reference-data",
    tags=["reference-data-admin"],
    dependencies=[Depends(require_roles(Role.ADMINISTRATOR))],
)

Name = Annotated[
    str,
    StringConstraints(
        strip_whitespace=True,
        min_length=1,
        max_length=NAME_MAX_LENGTH,
        pattern=r"^[^\x00]+$",
    ),
]
Code = Annotated[
    str, StringConstraints(pattern=CODE_PATTERN, max_length=CODE_MAX_LENGTH)
]


def _iana_timezone(value: str) -> str:
    try:
        return check_timezone(value)
    except InvalidTimezoneError:
        raise PydanticCustomError(
            "reference_timezone", "Use a valid IANA time zone."
        ) from None


Timezone = Annotated[
    str,
    StringConstraints(max_length=TIMEZONE_MAX_LENGTH),
    AfterValidator(_iana_timezone),
]
Domain = Annotated[
    str,
    StringConstraints(
        strip_whitespace=True, pattern=DOMAIN_PATTERN, max_length=DOMAIN_MAX_LENGTH
    ),
]
ExpectedVersion = Annotated[
    int, Query(ge=1, description="Version returned by the last read.")
]


class LocalizedReferenceInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    code: Code
    name_ru: Name
    name_en: Name


class CityReferenceInput(LocalizedReferenceInput):
    kind: Literal["cities"]
    timezone: Timezone


class PlaceReferenceInput(LocalizedReferenceInput):
    kind: Literal["dormitories", "faculties"]
    city_id: UUID


class LabelReferenceInput(LocalizedReferenceInput):
    kind: Literal["categories", "skill-tags"]


class DomainReferenceInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    kind: Literal["email-domains"]
    domain: Domain
    account_type: AccountType
    active: bool = Field(description="Accept new corporate addresses.")

    @field_validator("domain", mode="before")
    @classmethod
    def normalize_domain(cls, value: object) -> object:
        return value.lower() if isinstance(value, str) else value

    @field_validator("domain")
    @classmethod
    def validate_labels(cls, value: str) -> str:
        max_label_length = 63
        if any(len(label) > max_label_length for label in value.split(".")):
            raise PydanticCustomError(
                "reference_domain_label",
                "DNS labels can contain at most 63 characters.",
            )
        return value


ReferenceInput = Annotated[
    CityReferenceInput
    | PlaceReferenceInput
    | LabelReferenceInput
    | DomainReferenceInput,
    Field(discriminator="kind"),
]


class ReferenceIdentity(BaseModel):
    id: UUID
    version: int


class CityReference(CityReferenceInput, ReferenceIdentity):
    pass


class PlaceReference(PlaceReferenceInput, ReferenceIdentity):
    pass


class LabelReference(LabelReferenceInput, ReferenceIdentity):
    pass


class DomainReference(DomainReferenceInput, ReferenceIdentity):
    pass


ReferenceOutput = Annotated[
    CityReference | PlaceReference | LabelReference | DomainReference,
    Field(discriminator="kind"),
]


class ReferenceList(BaseModel):
    items: list[ReferenceOutput]


def _output(kind: ReferenceKind, row: ReferenceRow) -> ReferenceOutput:
    # Existing database rows may predate today's input validation.
    fields: dict[str, Any] = {"id": row.id, "version": row.version, "kind": kind.value}
    if isinstance(row, EmailDomain):
        return DomainReference.model_construct(
            **fields,
            domain=row.domain,
            account_type=row.account_type,
            active=row.active,
        )
    fields = {
        **fields,
        "code": row.code,
        "name_ru": row.name_ru,
        "name_en": row.name_en,
    }
    if isinstance(row, City):
        return CityReference.model_construct(**fields, timezone=row.timezone)
    if isinstance(row, (Dormitory, Faculty)):
        return PlaceReference.model_construct(**fields, city_id=row.city_id)
    return LabelReference.model_construct(**fields)


async def _entry(
    session: DbSession, kind: ReferenceKind, entry_id: UUID, version: int | None = None
) -> ReferenceRow:
    row = cast(
        ReferenceRow | None,
        await session.get(MODELS[kind], entry_id, with_for_update=version is not None),
    )
    if row is None:
        raise ProblemError(NOT_FOUND)
    if version is not None and version != row.version:
        raise ProblemError(STALE, current_version=row.version)
    return row


def _audit_fields(entry: ReferenceOutput) -> dict[str, Any]:
    fields = entry.model_dump(mode="json", exclude={"id", "kind"})
    if isinstance(entry, DomainReference):
        # Audit values are limited to 200 characters. DNS labels retain the full host.
        fields["domain_labels"] = fields.pop("domain").split(".")
    else:
        fields["reference_code"] = fields.pop("code")
    return fields


async def _audit(
    session: DbSession,
    permissions: Permissions,
    action: str,
    *,
    before: ReferenceOutput | None = None,
    after: ReferenceOutput | None = None,
) -> None:
    entry = after or before
    assert entry is not None  # noqa: S101
    old = _audit_fields(before) if before else None
    new = _audit_fields(after) if after else None
    if old is not None and new is not None:
        changed = [key for key in new if old[key] != new[key]]
        old, new = (
            {key: old[key] for key in changed},
            {key: new[key] for key in changed},
        )
    await record_action(
        session,
        actor_id=permissions.user_id,
        action=f"reference_data.{action}",
        object_type=entry.kind,
        object_id=entry.id,
        before=old,
        after=new,
    )


async def _flush(session: DbSession, *, deleting: bool = False) -> None:
    try:
        await session.flush()
    except IntegrityError as error:
        sqlstate = getattr(error.orig, "sqlstate", None)
        if sqlstate == "23505":
            raise ProblemError(DUPLICATE) from error
        if deleting and sqlstate in {"23001", "23503"}:
            # PostgreSQL reports RESTRICT and NO ACTION with different states.
            raise ProblemError(IN_USE) from error
        if sqlstate == "23503":
            raise ProblemError(CITY_UNKNOWN) from error
        raise


def _write_fields(kind: ReferenceKind, data: ReferenceInput) -> dict[str, Any]:
    if kind != data.kind:
        raise ProblemError(KIND_MISMATCH)
    return data.model_dump(exclude={"kind"})


@router.get("/{kind}", operation_id="listAdminReferenceData")
async def list_reference_data(kind: ReferenceKind, session: DbSession) -> ReferenceList:
    """List reference entries with both names and their current versions."""
    model = MODELS[kind]
    rows = await session.scalars(select(model).order_by(model.id))
    return ReferenceList(items=[_output(kind, cast(ReferenceRow, row)) for row in rows])


@router.get(
    "/{kind}/{entry_id}", responses=MISSING, operation_id="getAdminReferenceEntry"
)
async def get_reference_entry(
    kind: ReferenceKind, entry_id: UUID, session: DbSession
) -> ReferenceOutput:
    """Read one entry, including retired domains."""
    return _output(kind, await _entry(session, kind, entry_id))


@router.post(
    "/{kind}",
    status_code=201,
    responses=CONFLICT,
    operation_id="createAdminReferenceEntry",
)
async def create_reference_entry(
    kind: ReferenceKind,
    data: ReferenceInput,
    session: DbSession,
    permissions: Permissions,
) -> ReferenceOutput:
    """Create an entry in the selected reference table."""
    row = MODELS[kind](**_write_fields(kind, data))
    session.add(row)
    await _flush(session)
    result = _output(kind, row)
    await _audit(session, permissions, "create", after=result)
    return result


@router.put(
    "/{kind}/{entry_id}",
    responses={**MISSING, **CONFLICT},
    operation_id="updateAdminReferenceEntry",
)
async def update_reference_entry(  # noqa: PLR0913 - request parts
    *,
    kind: ReferenceKind,
    entry_id: UUID,
    version: ExpectedVersion,
    data: ReferenceInput,
    session: DbSession,
    permissions: Permissions,
) -> ReferenceOutput:
    """Replace editable values and advance the version."""
    fields = _write_fields(kind, data)
    row = await _entry(session, kind, entry_id, version)
    if (
        isinstance(row, Category)
        and row.id == FOOD_CATEGORY_ID
        and fields["code"] != row.code
    ):
        raise ProblemError(IN_USE)
    if isinstance(row, (Dormitory, Faculty)) and row.city_id != fields["city_id"]:
        raise ProblemError(CITY_FIXED)
    if isinstance(row, EmailDomain) and (
        row.domain != fields["domain"] or row.account_type != fields["account_type"]
    ):
        raise ProblemError(DOMAIN_FIXED)
    before = _output(kind, row)
    for key, value in fields.items():
        setattr(row, key, value)
    row.version += 1
    await _flush(session)
    result = _output(kind, row)
    await _audit(session, permissions, "update", before=before, after=result)
    return result


@router.delete(
    "/{kind}/{entry_id}",
    status_code=204,
    responses={**MISSING, **CONFLICT},
    operation_id="deleteAdminReferenceEntry",
)
async def delete_reference_entry(
    kind: ReferenceKind,
    entry_id: UUID,
    version: ExpectedVersion,
    session: DbSession,
    permissions: Permissions,
) -> Response:
    """Delete an unused entry or retire an email domain."""
    row = await _entry(session, kind, entry_id, version)
    if isinstance(row, Category) and row.id == FOOD_CATEGORY_ID:
        raise ProblemError(IN_USE)
    before = _output(kind, row)
    if isinstance(row, EmailDomain):
        if row.active:
            row.active = False
            row.version += 1
            await _flush(session)
            await _audit(
                session, permissions, "retire", before=before, after=_output(kind, row)
            )
    else:
        await session.delete(row)
        await _flush(session, deleting=True)
        await _audit(session, permissions, "delete", before=before)
    return Response(status_code=204)
