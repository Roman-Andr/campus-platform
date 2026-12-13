"""Canonical previews for the assistant's two member publication operations."""

from datetime import datetime
from typing import Any
from uuid import UUID
from zoneinfo import ZoneInfo

from pydantic import BaseModel, TypeAdapter
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Locale
from campus.core.i18n import N_, translate
from campus.core.web import Instant
from campus.modules.ai.privacy import Pseudonyms

PUBLISH_GIVEAWAY = "publish_giveaway"
PUBLISH_HELP = "publish_help_request"
PUBLICATION_LABELS = {
    PUBLISH_GIVEAWAY: N_("Publish a giveaway"),
    PUBLISH_HELP: N_("Publish a help request"),
}
PUBLICATION_PATHS = {
    PUBLISH_GIVEAWAY: "/api/v1/listings/giveaways",
    PUBLISH_HELP: "/api/v1/listings/help-requests",
}
PUBLICATION_CONSEQUENCE = N_(
    "The listing becomes visible to this audience as soon as you publish it."
)
_PUBLICATION_FIELDS = {"title", "description", "category_id", "visibility", "audience"}


def supported_fields(name: str) -> set[str]:
    if name == PUBLISH_GIVEAWAY:
        return _PUBLICATION_FIELDS | {"food_expires_at"}
    return _PUBLICATION_FIELDS | {
        "actual_until",
        "help_location",
        "points_duration_minutes",
    }


class AssistantListingPreview(BaseModel):
    kind: str
    title: str
    description: str
    visibility: str
    audience: str
    category_id: UUID
    category_name: str
    area_id: UUID
    area_name: str
    timezone: str
    deadline: Instant | None = None
    help_location: str | None = None
    points_duration_minutes: int | None = None


async def city_timezone(session: AsyncSession, user_id: UUID) -> str | None:
    from campus.modules.identity import User  # noqa: PLC0415
    from campus.modules.university import City  # noqa: PLC0415

    return await session.scalar(
        select(City.timezone)
        .join(User, User.city_id == City.id)
        .where(User.id == user_id)
    )


def publication_body(
    name: str,
    arguments: dict[str, Any],
    aliases: Pseudonyms,
    relative_deadline: datetime | None,
) -> dict[str, Any]:
    body = {key: value for key, value in arguments.items() if key != "until"}
    if name == PUBLISH_HELP:
        if relative_deadline is not None:
            if "actual_until" in body:
                raise ValueError("Provide only one relevance deadline")
            body["actual_until"] = relative_deadline.isoformat()
        # Reject timestamp coercion and missing timezone before domain dispatch.
        TypeAdapter(Instant).validate_python(body["actual_until"])
    for key in ("title", "description", "help_location"):
        if key in body and body[key] is not None:
            value = body[key]
            if not isinstance(value, str):
                raise ValueError("Publication text must be a string")
            formatted = aliases.restore(value).strip()
            if "\x00" in formatted:
                raise ValueError("NUL in publication text")
            body[key] = formatted
    if body["title"] is None or body["description"] is None:
        raise ValueError("Missing publication text")
    body["category_id"] = str(UUID(body["category_id"]))
    duration = body.get("points_duration_minutes")
    if duration is not None and type(duration) is not int:
        raise ValueError("Duration must be an integer")
    return body


async def publication_preview(
    session: AsyncSession, result: dict[str, Any], locale: Locale
) -> AssistantListingPreview:
    from campus.modules.listings import Category  # noqa: PLC0415
    from campus.modules.university import City, Dormitory, Faculty  # noqa: PLC0415

    areas = {
        "city": (City, "city_id"),
        "faculty": (Faculty, "faculty_id"),
        "dormitory": (Dormitory, "dormitory_id"),
    }
    area_type, area_key = areas[result["visibility"]]
    area = await session.get(area_type, UUID(result[area_key]))
    category = await session.get(Category, UUID(result["category_id"]))
    if not isinstance(area, (City, Faculty, Dormitory)) or category is None:
        raise RuntimeError("Published listing has no area or category")
    return AssistantListingPreview(
        kind=result["kind"],
        title=result["title"],
        description=result["description"],
        visibility=result["visibility"],
        audience=result["audience"],
        category_id=category.id,
        category_name=category.name_in(locale),
        area_id=area.id,
        area_name=area.name_in(locale),
        timezone=result["city_timezone"],
        deadline=result["expires_at"]
        if result["kind"] == "help" or result["is_food"]
        else None,
        help_location=result["help_location"],
        points_duration_minutes=result["points_duration_minutes"],
    )


def legacy_preview(preview: AssistantListingPreview, locale: Locale) -> str:
    """Show full confirmed contents even on clients predating the typed card."""
    area = {
        "city": N_("Campus city"),
        "faculty": N_("Campus faculty"),
        "dormitory": N_("Campus dormitory"),
    }[preview.visibility]
    audience = (
        N_("Students only")
        if preview.audience == "students"
        else N_("Campus community")
    )
    lines = [
        preview.description,
        f"{translate(N_('Category'), locale)}: {preview.category_name}",
        f"{translate(area, locale)}: {preview.area_name}",
        translate(audience, locale),
    ]
    if preview.help_location is not None:
        lines.append(
            f"{translate(N_('Pickup or meeting location'), locale)}: "
            f"{preview.help_location}"
        )
    if preview.deadline is not None:
        local = preview.deadline.astimezone(ZoneInfo(preview.timezone))
        lines.append(
            f"{translate(N_('Publication deadline'), locale)}: "
            f"{local.isoformat(sep=' ', timespec='minutes')} ({preview.timezone})"
        )
    if preview.kind == "help":
        if preview.points_duration_minutes is None:
            lines.append(translate(N_("Help without points"), locale))
        else:
            lines.append(
                translate(
                    N_("Help in exchange for points: {minutes} min"),
                    locale,
                    minutes=preview.points_duration_minutes,
                )
            )
    return "\n".join(lines)
