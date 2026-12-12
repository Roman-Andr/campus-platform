"""Immutable preview and tool input for ordinary members editing listings."""

from typing import Any
from uuid import UUID

from pydantic import BaseModel, ConfigDict, StrictStr
from pydantic.json_schema import SkipJsonSchema

from campus.core.i18n import N_
from campus.core.web import ProblemError, ProblemType

EDIT_LISTING = "edit_own_listing_text"

EDIT_SCOPE = ProblemType(
    "assistant-listing-edit-unavailable",
    409,
    N_("This listing cannot be edited here."),
    N_("Open the listing in Campus to check which edits are available."),
)
EDIT_STALE = ProblemType(
    "assistant-listing-edit-changed",
    409,
    N_("The listing has changed"),
    N_("Ask the assistant for a new preview using the current listing."),
)


class ListingEditProposal(BaseModel):
    model_config = ConfigDict(extra="forbid")

    listing_id: UUID
    title: StrictStr | SkipJsonSchema[None] = None
    description: StrictStr | SkipJsonSchema[None] = None


class AssistantListingText(BaseModel):
    title: str
    description: str


class AssistantListingEditPreview(BaseModel):
    before: AssistantListingText
    after: AssistantListingText


def editable_listing(listing: dict[str, Any], user_id: UUID) -> AssistantListingText:
    from campus.modules.listings import FORBIDDEN, ListingStatus  # noqa: PLC0415

    if listing["author_id"] != str(user_id):
        raise ProblemError(FORBIDDEN)
    if listing["kind"] == "publication" or listing["status"] not in (
        ListingStatus.ACTIVE,
        ListingStatus.BUSY,
    ):
        raise ProblemError(EDIT_SCOPE)
    return AssistantListingText(
        title=listing["title"], description=listing["description"]
    )
