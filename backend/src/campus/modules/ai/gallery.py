"""Owner-scoped gallery snapshots and immutable user selections."""

from typing import Any
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field
from pydantic.json_schema import SkipJsonSchema
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.i18n import N_
from campus.core.web import ProblemError, ProblemType

EDIT_GALLERY = "edit_own_listing_gallery"
GALLERY_CHANGED = ProblemType(
    "assistant-gallery-changed",
    409,
    N_("The gallery has changed"),
    N_("Ask for a new gallery preview before applying changes."),
)
GALLERY_UNAVAILABLE = ProblemType(
    "assistant-gallery-unavailable",
    409,
    N_("There are no editable photos in this listing."),
)
GALLERY_INVALID = ProblemType(
    "assistant-gallery-selection-invalid",
    422,
    N_("Choose a new order using only the photos shown in this preview."),
)
GALLERY_SEALED = ProblemType(
    "assistant-gallery-selection-locked",
    409,
    N_("The gallery selection is already locked."),
)


class GalleryProposal(BaseModel):
    model_config = ConfigDict(extra="forbid")
    listing_id: UUID


class GallerySelection(BaseModel):
    model_config = ConfigDict(extra="forbid")
    file_ids: list[UUID] = Field(max_length=10)


class AssistantGalleryPreview(BaseModel):
    before: list[UUID]
    after: list[UUID] | SkipJsonSchema[None] = Field(
        default=None, exclude_if=lambda value: value is None
    )


async def current_gallery(
    session: AsyncSession, target: dict[str, Any], owner: UUID
) -> list[UUID]:
    from campus.modules.files import ordered_listing_photos  # noqa: PLC0415
    from campus.modules.listings import FORBIDDEN, ListingStatus  # noqa: PLC0415

    if target["author_id"] != str(owner):
        raise ProblemError(FORBIDDEN)
    if target["status"] not in (
        ListingStatus.DRAFT,
        ListingStatus.ACTIVE,
        ListingStatus.BUSY,
    ):
        raise ProblemError(GALLERY_UNAVAILABLE)
    return [
        photo.id for photo in await ordered_listing_photos(session, UUID(target["id"]))
    ]


def seal_selection(preview: AssistantGalleryPreview, selected: list[UUID]) -> None:
    """Accept only a changed order or subset of photos the user previewed."""
    if preview.after is not None:
        if preview.after != selected:
            raise ProblemError(GALLERY_SEALED)
    elif (
        selected == preview.before
        or len(set(selected)) != len(selected)
        or not set(selected) <= set(preview.before)
    ):
        raise ProblemError(GALLERY_INVALID)
