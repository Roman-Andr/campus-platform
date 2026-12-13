"""Validate member proposals, run domain prechecks, and execute stored cards."""

import json
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import UTC, datetime, time, timedelta
from typing import Any, Literal
from uuid import UUID, uuid7
from zoneinfo import ZoneInfo

from fastapi import Request, status
from httpx2 import ASGITransport, AsyncClient
from pydantic import BaseModel, ConfigDict, Field, TypeAdapter, ValidationError
from pydantic.json_schema import SkipJsonSchema
from sqlalchemy import or_, select
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker
from starlette.types import Receive, Scope, Send

from campus.core import clock
from campus.core.i18n import N_, translate
from campus.core.web import (
    Instant,
    Principal,
    Problem,
    ProblemError,
    ProblemType,
    request_locale,
)
from campus.core.web.auth import MEMBER_ACTION
from campus.core.web.problems import NOT_FOUND, problem_from_error
from campus.core.web.routing import (
    IDEMPOTENCY_KEY_HEADER,
    MemberActionDispatch,
    check_account_gates,
)
from campus.modules.ai.gallery import (
    EDIT_GALLERY,
    GALLERY_CHANGED,
    GALLERY_UNAVAILABLE,
    AssistantGalleryPreview,
    GalleryProposal,
    current_gallery,
)
from campus.modules.ai.listing_edit import (
    EDIT_LISTING,
    EDIT_STALE,
    AssistantListingEditPreview,
    ListingEditProposal,
    editable_listing,
)
from campus.modules.ai.models import (
    ActionState,
    AssistantAction,
    AssistantConversation,
    AssistantTurn,
)
from campus.modules.ai.photo_assignment import (
    ATTACH_FAILED,
    ATTACH_PHOTO,
    HELP_PHOTO_DRAFT,
    PHOTO_DRAFT,
    PHOTO_DRAFT_KINDS,
    PHOTO_OPERATIONS,
    choose_photo,
    queue_attachment,
    validate_listing,
)
from campus.modules.ai.privacy import Pseudonyms
from campus.modules.ai.publishing import (
    PUBLICATION_CONSEQUENCE,
    PUBLICATION_LABELS,
    PUBLICATION_PATHS,
    PUBLISH_GIVEAWAY,
    PUBLISH_HELP,
    AssistantListingPreview,
    city_timezone,
    legacy_preview,
    publication_body,
    publication_preview,
    supported_fields,
)
from campus.modules.ai.read_tools import _FORWARDED_HEADERS, _inline

DRAFT = "draft_message"
CLARIFY = "clarify_action"
BOOK_RESOURCE = "book_resource_slot"
CANCEL_RESOURCE = "cancel_resource_booking"
ACTION_LABELS = {
    **PUBLICATION_LABELS,
    "reserve_giveaway": N_("Book this item"),
    "signup_event": N_("Sign up for this event"),
    "join_listing_waitlist": N_("Join the waitlist"),
    "respond_to_help": N_("Apply to help"),
    "join_listing_purchase": N_("Join this group purchase"),
    "cancel_my_listing_interaction": N_("Cancel my participation"),
    BOOK_RESOURCE: N_("Book this resource"),
    CANCEL_RESOURCE: N_("Cancel this resource booking"),
    EDIT_GALLERY: N_("Edit my listing photos"),
    DRAFT: N_("Send this message"),
    ATTACH_PHOTO: N_("Attach this photo"),
    PHOTO_DRAFT: N_("Create a private giveaway draft with this photo"),
    HELP_PHOTO_DRAFT: N_("Create a private help request draft with this photo"),
    EDIT_LISTING: N_("Edit my listing"),
}
CONSEQUENCES = {
    **dict.fromkeys(PUBLICATION_LABELS, PUBLICATION_CONSEQUENCE),
    "reserve_giveaway": N_("The item is held for you and the owner is notified."),
    "signup_event": N_(
        "A place is taken, or you join the queue if you chose that option."
    ),
    "join_listing_waitlist": N_(
        "You join the end of the queue and the organizer is notified."
    ),
    "respond_to_help": N_("The author is notified of your application."),
    "join_listing_purchase": N_(
        "The selected units are reserved for you. No payment is made here."
    ),
    "cancel_my_listing_interaction": N_(
        "Your participation is cancelled. The other party may be notified."
    ),
    BOOK_RESOURCE: N_("The selected slots are reserved for you."),
    CANCEL_RESOURCE: N_("All slots in this booking will be released."),
    EDIT_GALLERY: N_("Choose photos yourself, then confirm the displayed gallery."),
    DRAFT: N_("The recipient will receive the message below when you press Send."),
    ATTACH_PHOTO: N_("People who can see this listing will be able to see this photo."),
    **dict.fromkeys(
        PHOTO_DRAFT_KINDS,
        N_("Only you can see this draft. Edit and publish it separately."),
    ),
    EDIT_LISTING: N_("Only the title and description shown here can change."),
}
CHANGED = ProblemType(
    "assistant-action-changed",
    409,
    N_("The listing has changed"),
    N_("Open the listing for current availability and alternatives like the waitlist."),
)
EXPIRED = ProblemType(
    "assistant-action-expired",
    409,
    N_("The proposal has expired"),
    N_("Ask for a new proposal or open the listing to see current options."),
)
TERMINAL = ProblemType(
    "assistant-action-finished",
    409,
    N_("This proposal has already been resolved"),
)
WRONG_TIME = ProblemType(
    "assistant-action-time",
    409,
    N_("The listing starts at a different time"),
    N_("Check the listing for its scheduled time or choose another event."),
)
EVENT_FULL = ProblemType(
    "assistant-event-full",
    409,
    N_("The event is full"),
    N_("Open the event to check availability or join the waitlist."),
)


class RelativeTime(BaseModel):
    model_config = ConfigDict(extra="forbid")
    day: Literal[
        "today",
        "tomorrow",
        "monday",
        "tuesday",
        "wednesday",
        "thursday",
        "friday",
        "saturday",
        "sunday",
    ]
    local_time: time = Field(description="Local wall time in HH:MM format.")


class Clarification(BaseModel):
    model_config = ConfigDict(extra="forbid")
    question: str = Field(min_length=1, max_length=300)
    listing_ids: list[UUID] = Field(default_factory=list)


class AssistantOption(BaseModel):
    listing_id: UUID
    title: str


class AssistantMeetingChoice(BaseModel):
    id: UUID
    resource_id: UUID
    resource_name: str
    timezone: str
    meeting_capacity: int
    group_size: int
    resource_version: int
    starts_at: Instant
    ends_at: Instant
    slot_count: int
    expires_at: Instant


class ActionNotice(BaseModel):
    text: str
    path: str | None = None
    options: list[AssistantOption] = Field(default_factory=list)
    document_excluded: bool | SkipJsonSchema[None] = Field(
        default=None, exclude_if=lambda value: value is None
    )
    meeting_choices: list[AssistantMeetingChoice] | SkipJsonSchema[None] = Field(
        default=None, exclude_if=lambda value: value is None
    )


class AssistantActionParameters(BaseModel):
    text: str | None = None
    units: int | None = None
    slot_count: int | None = None
    join_queue: bool | None = None
    starts_at: str | None = None
    food_expires_at: Instant | None = None
    timezone: str | None = None
    interaction_id: UUID | None = None
    photo_id: UUID | None = None
    listing_version: int | SkipJsonSchema[None] = Field(
        default=None, exclude_if=lambda value: value is None
    )
    gallery: AssistantGalleryPreview | SkipJsonSchema[None] = Field(
        default=None, exclude_if=lambda value: value is None
    )
    listing_edit: AssistantListingEditPreview | SkipJsonSchema[None] = Field(
        default=None, exclude_if=lambda value: value is None
    )
    meeting_size: int | None = None
    meeting_ends_at: str | None = None


class AssistantMeetingInvitation(BaseModel):
    resource_id: UUID
    resource_name: str
    timezone: str
    starts_at: Instant
    ends_at: Instant


class AssistantActionCard(BaseModel):
    id: UUID
    operation: str
    label: str
    consequence: str
    target_id: UUID
    target_label: str
    parameters: AssistantActionParameters
    state: ActionState
    expires_at: Instant
    chat_id: UUID | None = None
    failure_text: str | None = None
    listing_preview: AssistantListingPreview | SkipJsonSchema[None] = Field(
        default=None, exclude_if=lambda value: value is None
    )
    meeting_invitation: AssistantMeetingInvitation | SkipJsonSchema[None] = Field(
        default=None, exclude_if=lambda value: value is None
    )


def action_card(row: AssistantAction, request: Request) -> AssistantActionCard:
    locale = request_locale(request)
    state = ActionState(row.state)
    if state == ActionState.PROPOSED and row.expires_at <= clock.now():
        state = ActionState.EXPIRED
    preview_data = row.parameters.get("listing_preview")
    preview = (
        AssistantListingPreview.model_validate(preview_data)
        if preview_data is not None
        else None
    )
    parameters = AssistantActionParameters.model_validate(row.parameters)
    if row.operation == HELP_PHOTO_DRAFT and state == ActionState.EXECUTED:
        parameters.listing_version = row.target_version
    if preview is not None:
        parameters.text = legacy_preview(preview, locale)
    failure = row.failure
    failure_text = None
    if failure:
        failure_text = (
            translate(ATTACH_FAILED.detail or ATTACH_FAILED.title, locale)
            if failure["code"] == ATTACH_FAILED.code
            else failure.get("detail") or failure["title"]
        )
    invitation = row.parameters.get("meeting_invitation")
    return AssistantActionCard(
        id=row.id,
        operation=row.operation,
        label=translate(ACTION_LABELS[row.operation], locale),
        consequence=translate(CONSEQUENCES[row.operation], locale),
        target_id=row.target_id,
        target_label=row.target_label,
        parameters=parameters,
        state=state,
        expires_at=row.expires_at,
        chat_id=row.chat_id,
        listing_preview=preview,
        meeting_invitation=AssistantMeetingInvitation.model_validate(invitation)
        if state == ActionState.EXECUTED and invitation is not None
        else None,
        failure_text=failure_text,
    )


async def actions_by_turn(
    session: AsyncSession, request: Request, turn_ids: list[UUID]
) -> dict[UUID, list[AssistantActionCard]]:
    if not turn_ids:
        return {}
    rows = (
        await session.scalars(
            select(AssistantAction)
            .where(AssistantAction.turn_id.in_(turn_ids))
            .order_by(AssistantAction.id)
        )
    ).all()
    versions = await _current_versions(session, rows)
    result: dict[UUID, list[AssistantActionCard]] = {}
    for row in rows:
        card = action_card(row, request)
        if (
            card.state == ActionState.PROPOSED
            and row.target_version is not None
            and row.target_version != versions.get(row.target_id)
        ):
            stale = as_domain_error(
                request,
                ProblemError(
                    {
                        EDIT_GALLERY: GALLERY_CHANGED,
                        EDIT_LISTING: EDIT_STALE,
                    }.get(row.operation, CHANGED)
                ),
            ).problem
            card = card.model_copy(
                update={"state": ActionState.EXPIRED, "failure_text": stale.detail}
            )
        result.setdefault(row.turn_id, []).append(card)
    return result


async def _current_versions(
    session: AsyncSession,
    rows: Sequence[AssistantAction],
) -> dict[UUID, int]:
    from campus.modules.booking import Resource  # noqa: PLC0415
    from campus.modules.listings import Listing  # noqa: PLC0415

    result: dict[UUID, int] = {}
    for model, resource in ((Listing, False), (Resource, True)):
        targets = {
            row.target_id
            for row in rows
            if row.state == ActionState.PROPOSED
            and row.target_version is not None
            and (row.operation == BOOK_RESOURCE) == resource
        }
        if targets:
            versions = await session.execute(
                select(model.id, model.version).where(model.id.in_(targets))
            )
            result.update((target, version) for target, version in versions)
    return result


@dataclass(frozen=True, slots=True)
class Operation:
    method: str
    path: str
    description: str
    schema: dict[str, Any]


class DomainError(Exception):
    def __init__(self, problem: Problem, headers: dict[str, str] | None = None) -> None:
        super().__init__(problem.code)
        self.problem = problem
        self.headers = headers or {}


def as_domain_error(request: Request, exc: ProblemError) -> DomainError:
    response = problem_from_error(request, exc)
    return DomainError(Problem.model_validate_json(bytes(response.body)), exc.headers)


def _body_schema(operation: dict[str, Any], document: dict[str, Any]) -> dict[str, Any]:
    schema = (
        operation.get("requestBody", {})
        .get("content", {})
        .get("application/json", {})
        .get("schema", {})
    )
    expanded: dict[str, Any] = _inline(schema, document)
    return next(
        (
            option
            for option in expanded.get("oneOf") or expanded.get("anyOf", [])
            if option.get("type") == "object"
        ),
        expanded,
    )


def _operation(
    method: str, path: str, data: dict[str, Any], document: dict[str, Any]
) -> Operation:
    body = _body_schema(data, document)
    properties = dict(body.get("properties", {}))
    required = list(body.get("required", []))
    for param in data.get("parameters", []):
        if param["in"] == "path":
            properties[param["name"]] = _inline(param["schema"], document)
            required.append(param["name"])
    return Operation(
        method,
        path,
        data.get("description") or data["summary"],
        {
            "type": "object",
            "properties": properties,
            "required": required,
            "additionalProperties": False,
        },
    )


def _api_operations(document: dict[str, Any]) -> dict[str, Operation]:
    needed = {
        *ACTION_LABELS.keys() - PHOTO_OPERATIONS,
        "create_chat",
        "send_message",
        "get_listing",
        "set_listing_photos",
        "edit_listing",
        "get_booking_resource",
        "get_public_profile",
    } - {DRAFT, EDIT_GALLERY, EDIT_LISTING}
    operations = {
        data["operationId"]: _operation(method, path, data, document)
        for path, entry in document["paths"].items()
        for method, data in entry.items()
        if method in {"get", "post", "put", "patch"}
        and data.get("operationId") in needed
        and (method != "put" or data["operationId"] == "set_listing_photos")
        and (method != "patch" or data["operationId"] == "edit_listing")
    }
    if operations.keys() != needed:
        raise RuntimeError("Assistant domain operations are missing from OpenAPI")
    gallery = operations["set_listing_photos"]
    if (
        gallery.method != "put"
        or gallery.path != "/api/v1/listings/{listing_id}/photos"
    ):
        raise RuntimeError("Invalid assistant gallery domain operation")
    return operations


def _publication_category(schema: dict[str, Any]) -> dict[str, Any]:
    uuid_type = {"type": "string", "format": "uuid"}
    match schema:
        case {"anyOf": [first, second], **metadata} if metadata.keys() <= {"title"}:
            for candidate, nullable in ((first, second), (second, first)):
                if candidate == uuid_type and nullable == {"type": "null"}:
                    return uuid_type
        case {
            "type": ["string", "null"] | ["null", "string"],
            "format": "uuid",
            **metadata,
        } if metadata.keys() <= {"title"}:
            return uuid_type
    raise RuntimeError("Invalid assistant publication category schema")


def _publication_operation(name: str, op: Operation) -> Operation:
    if op.path != PUBLICATION_PATHS[name]:
        raise RuntimeError(f"Invalid assistant publication operation: {name}")
    properties = {
        key: value
        for key, value in op.schema["properties"].items()
        if key in supported_fields(name)
    }
    # Domain schema allows null for regular editor drafts; confirmed
    # publications require an actual category.
    properties["category_id"] = _publication_category(properties["category_id"])
    required = [*op.schema["required"], "category_id"]
    description = (
        "Propose a new listing on the user's behalf, only when explicitly "
        "asked to publish or create one. Never invent the user's location, "
        "conditions or deadline. Use categories to get the correct category "
        "ID. Omit visibility and audience unless requested; the preview "
        "shows the effective scope and audience before publication. "
        + (
            "This publishes a help request. Supply the required relevance "
            "deadline as actual_until with offset or until as relative wall "
            "time in the user's campus. Ask only for missing details."
            if name == PUBLISH_HELP
            else "This publishes an item offered for free."
        )
    )
    if name == PUBLISH_HELP:
        properties["until"] = RelativeTime.model_json_schema()
        required.remove("actual_until")
    return Operation(
        op.method,
        op.path,
        description,
        {**op.schema, "properties": properties, "required": required},
    )


def action_catalog(document: dict[str, Any]) -> dict[str, Operation]:
    operations = _api_operations(document)
    catalog: dict[str, Operation] = {}
    for name in (
        ACTION_LABELS.keys()
        - PHOTO_OPERATIONS
        - {
            DRAFT,
            EDIT_GALLERY,
            EDIT_LISTING,
        }
    ):
        op = operations[name]
        if name == CANCEL_RESOURCE:
            valid_path = op.path == "/api/v1/me/resource-bookings/{booking_id}/cancel"
        else:
            prefix = (
                "/api/v1/resources/" if name == BOOK_RESOURCE else "/api/v1/listings/"
            )
            valid_path = op.path.startswith(prefix)
        if op.method != "post" or not valid_path:
            raise RuntimeError(f"Invalid assistant action: {name}")
        if name in PUBLICATION_PATHS:
            catalog[name] = _publication_operation(name, op)
            continue
        properties = dict(op.schema["properties"])
        required = list(op.schema["required"])
        description = op.description
        if name == "join_listing_purchase":
            properties["units"] = {**properties["units"], "default": 1}
            required.remove("units")
            description = (
                "Propose joining a group purchase. Pass any quantity the user "
                "specified as units. Omit units only when no quantity was given "
                "to show the default of one on the card."
            )
        if name == "reserve_giveaway":
            description = (
                "Propose reserving a giveaway. Use the ID from a single matching "
                "feed result directly. This tool checks whether it can be reserved."
            )
        if name == "signup_event":
            description = (
                "Propose joining an event or ride at its scheduled time. Use "
                "join_queue only if the user accepts the queue if full."
            )
            properties["when"] = {
                **RelativeTime.model_json_schema(),
                "description": (
                    "Optional check against the scheduled time. Supply only "
                    "when the user specifies a relative day and local time."
                ),
            }
        if name == "join_listing_waitlist":
            description = (
                "Propose joining the waitlist for a full listing when the user "
                "asks for the queue. For purchases, include units whenever "
                "the user specified a quantity, including numbers written as words."
            )
            properties["units"] = {
                **properties["units"],
                "description": (
                    "Exact number of purchase units requested, e.g. 3 for 'three "
                    "units'. For a purchase, omit only if no quantity was given "
                    "to use one. Omit for other listing kinds."
                ),
            }
        if name == BOOK_RESOURCE:
            # Meeting sizes can only originate from a server-stored UI choice.
            properties.pop("meeting_size", None)
            description = (
                "Propose booking a shared resource slot for user confirmation. "
                "Use starts_at from the matching free slot, including its local "
                "offset, or use when for a relative day and local wall time. "
                "Supply one of starts_at and when. Omit slot_count for one slot. "
                "For a group meeting, use find_meeting_options and let the user "
                "choose a room from the returned buttons instead."
            )
            properties["starts_at"] = {
                **properties["starts_at"],
                "description": "Copy starts_at from the matching free slot.",
            }
            properties["when"] = {
                **RelativeTime.model_json_schema(),
                "description": "Relative day and wall time in the resource's zone.",
            }
            required.remove("starts_at")
        if name == CANCEL_RESOURCE:
            description = (
                "Propose cancelling one of the user's upcoming room or equipment "
                "bookings. Use the booking ID from my_resource_bookings, not the "
                "resource ID. If multiple bookings match, ask which one before "
                "proposing. The proposal is not a cancellation."
            )
        catalog[name] = Operation(
            op.method,
            op.path,
            description,
            {**op.schema, "properties": properties, "required": required},
        )
    catalog[DRAFT] = Operation(
        "",
        "",
        "Prepare a private message draft without sending it. If the user gives "
        "a recipient UUID, pass it directly as recipient_id. If the recipient "
        "is unidentified, call clarify_action instead. Preserve quoted message "
        "text exactly.",
        {
            "type": "object",
            "properties": {
                "recipient_id": operations["create_chat"].schema["properties"][
                    "recipient_id"
                ],
                "text": operations["send_message"].schema["properties"]["text"],
            },
            "required": ["recipient_id", "text"],
            "additionalProperties": False,
        },
    )
    catalog[ATTACH_PHOTO] = Operation(
        "",
        "",
        "Propose adding the one photo the user uploaded to their own "
        "existing listing, only on explicit request. Pass the listing ID "
        "from my_listings, or clarify if the listing is not clear. The "
        "attachment is selected by Campus, not by the tool.",
        {
            "type": "object",
            "properties": {"listing_id": {"type": "string", "format": "uuid"}},
            "required": ["listing_id"],
            "additionalProperties": False,
        },
    )
    catalog[PHOTO_DRAFT] = Operation(
        "",
        "",
        "Propose a new private giveaway draft with the user's single photo "
        "only on explicit request. Supply their title and description, never "
        "a photo ID. Do not publish or claim success.",
        {
            "type": "object",
            "properties": {
                key: operations[PUBLISH_GIVEAWAY].schema["properties"][key]
                for key in ("title", "description")
            },
            "required": ["title", "description"],
            "additionalProperties": False,
        },
    )
    catalog[HELP_PHOTO_DRAFT] = Operation(
        "",
        "",
        "Propose a new private help request draft with the user's single photo "
        "only on explicit request. Supply their title and description, never "
        "a photo ID. Do not publish or claim success.",
        {
            "type": "object",
            "properties": {
                key: operations[PUBLISH_HELP].schema["properties"][key]
                for key in ("title", "description")
            },
            "required": ["title", "description"],
            "additionalProperties": False,
        },
    )
    catalog[EDIT_GALLERY] = Operation(
        "",
        "",
        "Open the user's own listing gallery for manual photo selection. "
        "Pass only the exact listing ID. The user selects thumbnails and reviews "
        "the new order. Do not resolve visual descriptions or choose photos.",
        GalleryProposal.model_json_schema(),
    )
    catalog[EDIT_LISTING] = Operation(
        "",
        "",
        "Propose changing the title and/or description of the user's own listing. "
        "Use its ID and the complete replacement text for each requested field. "
        "Omit unchanged fields. This only creates a before/after preview.",
        ListingEditProposal.model_json_schema(),
    )
    catalog[CLARIFY] = Operation(
        "",
        "",
        "Call this before answering when a required parameter is missing "
        "or ambiguous. The question is displayed in a clarification card. "
        "Include matching visible listing IDs as choices when available.",
        Clarification.model_json_schema(),
    )
    return catalog


_WEEKDAYS = (
    "monday",
    "tuesday",
    "wednesday",
    "thursday",
    "friday",
    "saturday",
    "sunday",
)


def resolve_time(value: RelativeTime, zone: str, now: datetime) -> datetime:
    tz = ZoneInfo(zone)
    today = now.astimezone(tz).date()
    if value.day == "today":
        days = 0
    elif value.day == "tomorrow":
        days = 1
    else:
        days = (_WEEKDAYS.index(value.day) - today.weekday()) % len(_WEEKDAYS) or len(
            _WEEKDAYS
        )
    if value.local_time.tzinfo is not None:
        raise ValueError("Expected wall time without an offset")
    wall = datetime.combine(today + timedelta(days=days), value.local_time)
    local = wall.replace(tzinfo=tz, fold=0)
    if local.utcoffset() != local.replace(fold=1).utcoffset():
        raise ValueError("The local time is ambiguous or does not exist")
    return local


class MemberDomain:
    def __init__(self, request: Request, user_id: UUID) -> None:
        self.request = request
        self.user_id = user_id
        self.document = request.app.openapi()
        self.operations = _api_operations(self.document)

    async def call(
        self,
        session: AsyncSession,
        key: UUID,
        operation: str,
        path_parameters: dict[str, str],
        body: dict[str, Any] | None = None,
    ) -> dict[str, Any]:
        op = self.operations[operation]
        path = op.path.format(
            **{name: UUID(value) for name, value in path_parameters.items()}
        )
        dispatch = MemberActionDispatch(
            op.method.upper(), operation, self.user_id, session, key
        )

        async def member_app(scope: Scope, receive: Receive, send: Send) -> None:
            await self.request.app({**scope, MEMBER_ACTION: dispatch}, receive, send)

        headers = {
            name: value
            for name in _FORWARDED_HEADERS
            if (value := self.request.headers.get(name)) is not None
        }
        headers[IDEMPOTENCY_KEY_HEADER] = str(key)
        async with AsyncClient(
            transport=ASGITransport(app=member_app),
            base_url="http://assistant.internal",
            headers=headers,
        ) as client:
            response = await client.request(op.method.upper(), path, json=body)
        if not response.is_success:
            raise DomainError(
                Problem.model_validate(response.json()),
                {"Retry-After": value}
                if (value := response.headers.get("Retry-After"))
                else None,
            )
        if response.status_code == status.HTTP_204_NO_CONTENT:
            return {}
        result: dict[str, Any] = response.json()
        return result

    async def listing(
        self, session: AsyncSession, key: UUID, listing_id: UUID
    ) -> dict[str, Any]:
        return await self.call(
            session, key, "get_listing", {"listing_id": str(listing_id)}
        )

    async def cancel_resource(
        self, session: AsyncSession, key: UUID, booking_id: UUID
    ) -> dict[str, Any]:
        return await self.call(
            session, key, CANCEL_RESOURCE, {"booking_id": str(booking_id)}
        )

    async def _create_giveaway_photo_draft(
        self, session: AsyncSession, row: AssistantAction
    ) -> tuple[UUID, int]:
        operation = self.operations[PUBLISH_GIVEAWAY]
        if (
            operation.method != "post"
            or operation.path != PUBLICATION_PATHS[PUBLISH_GIVEAWAY]
        ):
            raise RuntimeError("Invalid giveaway draft endpoint")
        listing = await self.call(
            session,
            row.id,
            PUBLISH_GIVEAWAY,
            {},
            {
                "title": row.target_label,
                "description": row.parameters["text"],
                "draft": True,
            },
        )
        if listing["kind"] != "giveaway" or listing["status"] != "draft":
            raise ProblemError(ATTACH_FAILED)
        return UUID(listing["id"]), int(listing["version"])

    async def queue_photo_draft(
        self, session: AsyncSession, row: AssistantAction
    ) -> None:
        from campus.modules.listings import create_private_help_draft  # noqa: PLC0415

        settings = self.request.app.state.settings
        if row.operation == HELP_PHOTO_DRAFT:
            draft = await create_private_help_draft(
                session,
                settings,
                self.user_id,
                row.target_label,
                row.parameters["text"],
            )
            target = (draft.id, draft.version)
        elif row.operation == PHOTO_DRAFT:
            target = await self._create_giveaway_photo_draft(session, row)
        else:
            raise ProblemError(ATTACH_FAILED)
        await queue_attachment(session, settings, self.user_id, row, target=target)
        # The proposal changes target only after draft and queue staging succeed.
        row.target_id, row.target_version = target

    async def execute(self, session: AsyncSession, action: AssistantAction) -> None:
        if action.operation in PUBLICATION_PATHS:
            await self._publish(session, action)
            return
        if action.operation == DRAFT:
            chat = await self.call(
                session,
                action.id,
                "create_chat",
                {},
                {"recipient_id": str(action.target_id)},
            )
            chat_id = UUID(chat["id"])
            await self.call(
                session,
                action.id,
                "send_message",
                {"chat_id": str(chat_id)},
                {"client_id": str(action.id), "text": action.parameters["text"]},
            )
            action.chat_id = chat_id
            return

        if action.operation == BOOK_RESOURCE:
            await self._book(session, action)
            return

        if action.operation == CANCEL_RESOURCE:
            await self.cancel_resource(session, action.id, action.target_id)
            return

        path = {"listing_id": str(action.target_id)}
        if action.operation == EDIT_GALLERY:
            preview = AssistantGalleryPreview.model_validate(
                action.parameters["gallery"]
            )
            if preview.after is None:
                raise ProblemError(GALLERY_CHANGED)
            await self.call(
                session,
                action.id,
                "set_listing_photos",
                path,
                {"file_ids": [str(photo) for photo in preview.after]},
            )
            return
        if action.operation == EDIT_LISTING:
            edit_preview = AssistantListingEditPreview.model_validate(
                action.parameters["listing_edit"]
            )
            await self.call(
                session,
                action.id,
                "edit_listing",
                path,
                {**edit_preview.after.model_dump(), "version": action.target_version},
            )
            return
        body = dict(action.parameters)
        body.pop("starts_at", None)
        body.pop("food_expires_at", None)
        body.pop("timezone", None)
        if action.operation == "cancel_my_listing_interaction":
            path["interaction_id"] = body.pop("interaction_id")
        result = await self.call(
            session, action.id, action.operation, path, body or None
        )
        if (
            action.operation == "signup_event"
            and result["result"] != "registered"
            and (result["result"] != "queued" or not body["join_queue"])
        ):
            raise as_domain_error(self.request, ProblemError(EVENT_FULL))

    async def _publish(self, session: AsyncSession, action: AssistantAction) -> None:
        body = action.parameters["publication_body"]
        result = await self.call(session, action.id, action.operation, {}, body)
        locale = action.parameters.get("preview_locale") or request_locale(self.request)
        preview = await publication_preview(session, result, locale)
        if (saved := action.parameters.get("listing_preview")) is not None:
            previous = AssistantListingPreview.model_validate(saved)
            if previous != preview:
                raise as_domain_error(self.request, ProblemError(CHANGED))
            action.target_id = UUID(result["id"])
            return
        # Initial execution runs in the rolled-back domain precheck. Persist
        # only the immutable user preview, never the rolled-back listing ID.
        if result["is_food"] and preview.deadline is not None:
            body["food_expires_at"] = preview.deadline.isoformat()
        action.parameters["listing_preview"] = preview.model_dump(mode="json")
        action.parameters["preview_locale"] = locale
        if preview.deadline is not None:
            action.expires_at = min(action.expires_at, preview.deadline)

    async def _book(self, session: AsyncSession, action: AssistantAction) -> None:
        parameters = action.parameters
        body = {key: parameters[key] for key in ("starts_at", "slot_count")}
        if "meeting_size" in parameters:
            body["meeting_size"] = parameters["meeting_size"]
        result = await self.call(
            session,
            action.id,
            action.operation,
            {"resource_id": str(action.target_id)},
            body,
        )
        if "meeting_size" not in parameters:
            return
        if action.state == ActionState.CONFIRMED:
            # Only the actual committed booking can grant the invitation. A
            # dry-run booking ID is never persisted or disclosed.
            invitation = AssistantMeetingInvitation.model_validate(
                {key: result[key] for key in AssistantMeetingInvitation.model_fields}
            )
            action.parameters = {
                **parameters,
                "meeting_invitation": invitation.model_dump(mode="json"),
            }
        else:
            end = datetime.fromisoformat(result["ends_at"])
            parameters["meeting_ends_at"] = end.astimezone(
                ZoneInfo(parameters["timezone"])
            ).isoformat()

    async def lock_resource(
        self, session: AsyncSession, key: UUID, resource_id: UUID
    ) -> dict[str, Any]:
        from campus.modules.booking import resource_and_zone  # noqa: PLC0415

        await resource_and_zone(session, resource_id, lock=True)
        return await self.call(
            session, key, "get_booking_resource", {"resource_id": str(resource_id)}
        )

    async def lock_listing(
        self, session: AsyncSession, key: UUID, listing_id: UUID
    ) -> dict[str, Any]:
        # Lock the same aggregate used by normal domain writers before
        # reading the version that the proposal will bind to.
        from campus.modules.listings import locked  # noqa: PLC0415

        visible = await self.listing(session, key, listing_id)
        listing = await locked(session, listing_id)
        # The first read may still be present in the identity map. Read the
        # committed version under the same lock the domain writers use.
        await session.refresh(listing)
        if listing.version != visible["version"]:
            return await self.listing(session, key, listing_id)
        return visible


class Proposals:
    """Collect cards and notices for one model run, with independent budgets."""

    def __init__(
        self,
        request: Request,
        principal: Principal,
        sessions: async_sessionmaker[AsyncSession],
        conversation_id: UUID,
        photo_ids: Sequence[UUID] = (),
    ) -> None:
        self.conversation_id = conversation_id
        self.photo_ids = photo_ids
        self.request = request
        self.principal = principal
        self.domain = MemberDomain(request, principal.user_id)
        self.catalog = action_catalog(self.domain.document)
        self.settings = request.app.state.settings
        self.locale = request_locale(request)
        self.sessions = sessions
        self.cards: list[AssistantAction] = []
        self.notices: list[ActionNotice] = []
        self.action_calls = 0
        self.clarifications = 0

    def record_meeting_choices(self, data: dict[str, Any]) -> None:
        cutoff = clock.now() + self.settings.assistant_action_ttl
        choices = [
            AssistantMeetingChoice.model_validate(
                {
                    **item,
                    "id": uuid7(),
                    "expires_at": min(
                        cutoff, datetime.fromisoformat(item["starts_at"])
                    ),
                }
            )
            for item in data["items"]
        ]
        if choices:
            self.notices.append(
                ActionNotice(
                    text=translate(
                        N_("Choose a meeting slot, then confirm to book it."),
                        self.locale,
                    ),
                    meeting_choices=choices,
                )
            )

    def notice(self, text: str, path: str | None = None) -> str:
        self.notices.append(ActionNotice(text=text, path=path))
        return json.dumps({"campus_action_notice": text, "screen": path})

    def refuse(self, operation: str) -> bool:
        """Recognize unlisted mutations without registering them as tools."""
        for path, entry in self.domain.document["paths"].items():
            if any(
                entry.get(method, {}).get("operationId") == operation
                for method in ("post", "put", "patch", "delete")
            ):
                self.notice(
                    translate(
                        N_("Open the regular Campus screen to do this yourself."),
                        self.locale,
                    ),
                    _fallback_path(path),
                )
                return True
        if operation.startswith(("create_", "delete_", "transfer_", "mark_", "admin_")):
            self.notice(
                translate(
                    N_("Open the regular Campus screen to do this yourself."),
                    self.locale,
                ),
                "/profile" if "points" in operation else "/",
            )
            return True
        return False

    async def propose(
        self, name: str, arguments: dict[str, Any], aliases: Pseudonyms
    ) -> str:
        if name == CLARIFY:
            return await self._clarify(arguments, aliases)
        self.action_calls += 1
        if self.action_calls > self.settings.assistant_action_limit:
            if self.action_calls == self.settings.assistant_action_limit + 1:
                self.notice(
                    translate(N_("Ask again to propose more actions."), self.locale),
                    "/",
                )
            return '{"campus_action_error":"limit"}'
        action_id = uuid7()
        try:
            operation = self.catalog[name]
            if arguments.keys() - operation.schema["properties"].keys() or (
                set(operation.schema["required"]) - arguments.keys()
            ):
                raise ValueError("Missing or extra arguments")
            async with self.sessions() as session:
                savepoint = await session.begin_nested()
                try:
                    await check_account_gates(self.request, session, self.principal)
                    action = (
                        await self._prepare_attachment(
                            session, action_id, name, arguments, aliases
                        )
                        if name in PHOTO_OPERATIONS
                        else await self._prepare(
                            session, action_id, name, arguments, aliases
                        )
                    )
                    # Cancellation needs the checked booking snapshot for the
                    # card; _prepare already called the domain endpoint for it.
                    if name not in PHOTO_OPERATIONS | {CANCEL_RESOURCE, EDIT_GALLERY}:
                        await self.domain.execute(session, action)
                    await session.flush()
                finally:
                    # Domain writes, deadlines, outbox and their locks are
                    # transactional. Nothing from the dry run is committed.
                    await savepoint.rollback()
        except ValueError, TypeError, AttributeError, ValidationError:
            return self.notice(
                translate(N_("Some action parameters are invalid."), self.locale), "/"
            )
        except ProblemError as exc:
            return self._precheck_failure(as_domain_error(self.request, exc), arguments)
        except DomainError as exc:
            return self._precheck_failure(exc, arguments)
        action.chat_id = None
        self.cards.append(action)
        return '{"campus_action":"proposed_for_user_confirmation"}'

    def _precheck_failure(self, exc: DomainError, arguments: dict[str, Any]) -> str:
        # Domain errors can include account-specific details. Keep them
        # in the private UI and pass only a stable code back to the provider.
        resource_id = arguments.get("resource_id")
        target = resource_id or arguments.get("listing_id")
        path = (
            "/"
            if exc.problem.status in {403, 404}
            else "/my/resource-bookings"
            if "booking_id" in arguments
            else "/"
            if target is None
            else f"/resources/{UUID(target)}"
            if resource_id
            else f"/listings/{UUID(target)}"
        )
        self.notice(exc.problem.detail or exc.problem.title, path)
        return json.dumps({"campus_action_error": exc.problem.code})

    async def _prepare_attachment(
        self,
        session: AsyncSession,
        key: UUID,
        name: str,
        arguments: dict[str, Any],
        aliases: Pseudonyms,
    ) -> AssistantAction:
        from campus.modules.listings import locked  # noqa: PLC0415

        parameters: dict[str, Any] = {}
        if name in PHOTO_DRAFT_KINDS:
            title = aliases.restore(arguments["title"]).strip()
            description = aliases.restore(arguments["description"]).strip()
            if (
                not title
                or not description
                or "\x00" in title
                or "\x00" in description
                or len(title) > self.settings.listing_title_max_length
                or len(description) > self.settings.listing_description_max_length
            ):
                raise ValueError("Invalid photo draft text")
            target_id, label, version = key, title, None
            parameters["text"] = description
        else:
            target_id = UUID(arguments["listing_id"])
            model = await self.domain.lock_listing(session, key, target_id)
            listing_row = await locked(session, target_id)
            validate_listing(listing_row, self.principal.user_id)
            label, version = model["title"], model["version"]
        photo_id = await choose_photo(
            session,
            self.settings,
            self.principal.user_id,
            self.conversation_id,
            self.photo_ids,
        )
        parameters["photo_id"] = str(photo_id)
        return AssistantAction(
            id=key,
            operation=name,
            target_id=target_id,
            target_label=label,
            target_version=version,
            parameters=parameters,
            expires_at=clock.now() + self.settings.assistant_action_ttl,
            state=ActionState.PROPOSED,
        )

    async def _prepare(
        self,
        session: AsyncSession,
        key: UUID,
        name: str,
        arguments: dict[str, Any],
        aliases: Pseudonyms,
    ) -> AssistantAction:
        expires_at = clock.now() + self.settings.assistant_action_ttl
        parameters: dict[str, Any]
        if name == DRAFT:
            target_id = UUID(arguments["recipient_id"])
            profile = await self.domain.call(
                session,
                key,
                "get_public_profile",
                {"user_id": str(target_id)},
            )
            text = aliases.restore(arguments["text"])
            if "\x00" in text:
                raise ValueError("NUL in draft text")
            label = f"{profile['first_name']} {profile['last_name']}"
            parameters = {"text": text}
            version = None
        elif name in PUBLICATION_PATHS:
            relative = None
            if name == PUBLISH_HELP:
                if ("until" in arguments) == ("actual_until" in arguments):
                    raise ValueError("Provide exactly one relevance deadline")
                if "until" in arguments:
                    zone = await city_timezone(session, self.principal.user_id)
                    if zone is None:
                        raise ProblemError(NOT_FOUND)
                    relative = resolve_time(
                        RelativeTime.model_validate(arguments["until"]),
                        zone,
                        clock.now(),
                    )
            body = publication_body(name, arguments, aliases, relative)
            target_id, label, version = key, body["title"], None
            parameters = {"publication_body": body}
        elif name == BOOK_RESOURCE:
            target_id = UUID(arguments["resource_id"])
            resource = await self.domain.lock_resource(session, key, target_id)
            label, version = resource["name"], resource["version"]
            parameters = _resource_parameters(arguments, resource["timezone"])
        elif name == CANCEL_RESOURCE:
            target_id = UUID(arguments["booking_id"])
            booking = await self.domain.cancel_resource(session, key, target_id)
            label, version = booking["resource_name"], None
            start = datetime.fromisoformat(booking["starts_at"])
            zone = booking["timezone"]
            expires_at = min(expires_at, start)
            parameters = {
                "starts_at": start.astimezone(ZoneInfo(zone)).isoformat(),
                "timezone": zone,
                "slot_count": booking["slot_count"],
            }
        else:
            target_id = UUID(arguments["listing_id"])
            listing = await self.domain.lock_listing(session, key, target_id)
            label, version = listing["title"], listing["version"]
            parameters = await self._prepare_listing_parameters(
                session, name, arguments, aliases, listing=listing
            )
            expires_at = _listing_action_expiry(name, parameters, expires_at)
        return AssistantAction(
            id=key,
            operation=name,
            parameters=parameters,
            target_id=target_id,
            target_label=label,
            target_version=version,
            expires_at=expires_at,
            state=ActionState.PROPOSED,
        )

    async def _prepare_listing_parameters(
        self,
        session: AsyncSession,
        name: str,
        arguments: dict[str, Any],
        aliases: Pseudonyms,
        *,
        listing: dict[str, Any],
    ) -> dict[str, Any]:
        if name == EDIT_GALLERY:
            photos = await current_gallery(session, listing, self.principal.user_id)
            if not photos:
                raise ProblemError(GALLERY_UNAVAILABLE)
            parameters = {
                "gallery": AssistantGalleryPreview(before=photos).model_dump(
                    mode="json"
                )
            }
        elif name == EDIT_LISTING:
            parameters = _listing_edit_parameters(
                arguments, listing, self.principal.user_id, aliases
            )
        else:
            parameters = _listing_parameters(self.request, name, arguments, listing)
        if listing["is_food"] and (deadline := listing["expires_at"]) is not None:
            parameters["food_expires_at"] = deadline
        return parameters

    async def _clarify(self, arguments: dict[str, Any], aliases: Pseudonyms) -> str:
        self.clarifications += 1
        if self.clarifications >= self.settings.assistant_clarification_limit + 1:
            if self.clarifications == self.settings.assistant_clarification_limit + 1:
                return self.notice(
                    translate(
                        N_("Continue on the Campus screen to choose the details."),
                        self.locale,
                    ),
                    "/",
                )
            return '{"campus_action_error":"clarification_limit"}'
        try:
            question = Clarification.model_validate(arguments)
        except ValidationError:
            return '{"campus_action_error":"invalid_clarification"}'
        options = []
        async with self.sessions() as session:
            ids = list(dict.fromkeys(question.listing_ids))[
                : self.settings.assistant_read_calls
            ]
            for listing_id in ids:
                try:
                    listing = await self.domain.listing(session, uuid7(), listing_id)
                except DomainError:
                    continue
                options.append(
                    AssistantOption(listing_id=listing_id, title=listing["title"])
                )
        text = aliases.restore(question.question)
        if "\x00" not in text:
            self.notices.append(ActionNotice(text=text, options=options))
        return '{"campus_action":"clarification_shown"}'


def _fallback_path(path: str) -> str:
    screens = (
        ("/admin", "/settings"),
        ("/complaint", "/profile/complaints"),
        ("/privacy", "/profile/details-privacy"),
        ("/message-policy", "/profile/message-policy"),
        ("account-deletion", "/settings/account-deletion"),
        ("/chats", "/chats"),
        ("/listings/", "/my-listings"),
    )
    return next((screen for segment, screen in screens if segment in path), "/")


def _resource_parameters(arguments: dict[str, Any], zone: str) -> dict[str, Any]:
    if ("when" in arguments) == ("starts_at" in arguments):
        raise ValueError("Provide exactly one absolute or relative start time.")
    count = arguments.get("slot_count", 1)
    if type(count) is not int:
        raise ValueError("Expected a whole slot count.")
    if "when" in arguments:
        start = resolve_time(
            RelativeTime.model_validate(arguments["when"]), zone, clock.now()
        )
    else:
        start = TypeAdapter(Instant).validate_python(arguments["starts_at"])
    return {
        "starts_at": start.astimezone(ZoneInfo(zone)).isoformat(),
        "timezone": zone,
        "slot_count": count,
    }


def _listing_edit_parameters(
    arguments: dict[str, Any],
    listing: dict[str, Any],
    user_id: UUID,
    aliases: Pseudonyms,
) -> dict[str, Any]:
    edit = ListingEditProposal.model_validate(arguments)
    before = editable_listing(listing, user_id)
    changes: dict[str, str] = {}
    for name in ("title", "description"):
        if name in edit.model_fields_set:
            value = getattr(edit, name)
            if value is None:
                raise ValueError("Explicit null is not replacement text")
            value = aliases.restore(value)
            if "\x00" in value:
                raise ValueError("NUL in listing text")
            changes[name] = value
    after = before.model_copy(update=changes)
    if before == after:
        raise ValueError("Nothing to edit")
    return {
        "listing_edit": AssistantListingEditPreview(
            before=before, after=after
        ).model_dump()
    }


def _listing_action_expiry(
    name: str, parameters: dict[str, Any], expires_at: datetime
) -> datetime:
    if name == "reserve_giveaway" and (deadline := parameters.get("food_expires_at")):
        return min(expires_at, datetime.fromisoformat(deadline))
    return expires_at


def _listing_parameters(
    request: Request, name: str, arguments: dict[str, Any], listing: dict[str, Any]
) -> dict[str, Any]:
    parameters = {
        key: value
        for key, value in arguments.items()
        if key not in {"listing_id", "when"}
    }
    if name == "signup_event":
        parameters.setdefault("join_queue", False)
        if starts := listing["event_starts_at"]:
            scheduled = datetime.fromisoformat(starts)
            zone = listing["city_timezone"]
            if "when" in arguments:
                selected = resolve_time(
                    RelativeTime.model_validate(arguments["when"]), zone, clock.now()
                )
                if selected.astimezone(UTC) != scheduled:
                    raise as_domain_error(request, ProblemError(WRONG_TIME))
            parameters["starts_at"] = scheduled.astimezone(ZoneInfo(zone)).isoformat()
            parameters["timezone"] = zone
    if name == "join_listing_purchase" or (
        name == "join_listing_waitlist" and listing["kind"] == "purchase"
    ):
        if parameters.get("units") is None:
            parameters["units"] = 1
    elif name == "join_listing_waitlist":
        parameters.pop("units", None)
    if name == "cancel_my_listing_interaction":
        parameters["interaction_id"] = str(UUID(parameters["interaction_id"]))
    # FastAPI validates the domain request during precheck. Reject coercions
    # here so that the exact values shown on the card are the values applied.
    if "units" in parameters and type(parameters["units"]) is not int:
        raise ValueError("Expected whole units")
    if "join_queue" in parameters and type(parameters["join_queue"]) is not bool:
        raise ValueError("Expected a boolean")
    return parameters


async def prepare_meeting_choice(
    request: Request,
    session: AsyncSession,
    principal: Principal,
    turn_id: UUID,
    choice: AssistantMeetingChoice,
) -> AssistantAction:
    """Revalidate the exact room/time stored before the user's choice."""
    domain = MemberDomain(request, principal.user_id)
    key = uuid7()
    savepoint = await session.begin_nested()
    try:
        resource = await domain.lock_resource(session, key, choice.resource_id)
        if resource["version"] != choice.resource_version:
            raise as_domain_error(request, ProblemError(CHANGED))
        parameters: dict[str, Any] = {
            "starts_at": choice.starts_at.astimezone(
                ZoneInfo(choice.timezone)
            ).isoformat(),
            "timezone": choice.timezone,
            "slot_count": choice.slot_count,
            "meeting_size": choice.group_size,
            "meeting_option_id": str(choice.id),
        }
        row = AssistantAction(
            id=key,
            turn_id=turn_id,
            operation=BOOK_RESOURCE,
            parameters=parameters,
            target_id=choice.resource_id,
            target_label=choice.resource_name,
            target_version=choice.resource_version,
            expires_at=choice.expires_at,
            state=ActionState.PROPOSED,
        )
        await domain.execute(session, row)
        if datetime.fromisoformat(parameters["meeting_ends_at"]) != choice.ends_at:
            raise as_domain_error(request, ProblemError(CHANGED))
    finally:
        # Capacity, queue and limits are checked through normal booking; release
        # the test booking and all its transactional jobs before storing a card.
        await savepoint.rollback()
    session.add(row)
    await session.flush()
    return row


async def owned_action(
    session: AsyncSession,
    action_id: UUID,
    user_id: UUID,
    *,
    meeting_history_cutoff: datetime,
    conversation_id: UUID | None = None,
) -> AssistantAction:
    # An explicit conversation binds the active UI's card to that thread.
    # Without it, legacy callers resolve the original owned turn by card UUID.
    option = AssistantAction.parameters["meeting_option_id"].astext
    statement = (
        select(AssistantAction)
        .join(AssistantTurn, AssistantTurn.id == AssistantAction.turn_id)
        .where(
            AssistantAction.id == action_id,
            AssistantTurn.user_id == user_id,
            AssistantTurn.answer.is_not(None),
            or_(option.is_(None), AssistantTurn.created_at > meeting_history_cutoff),
        )
        .with_for_update(of=AssistantAction)
    )
    if conversation_id is not None:
        active_conversation = (
            select(AssistantConversation.id)
            .where(
                AssistantConversation.id == conversation_id,
                AssistantConversation.user_id == user_id,
                AssistantConversation.deleted_at.is_(None),
            )
            .scalar_subquery()
        )
        statement = statement.where(
            AssistantTurn.conversation_id == conversation_id,
            or_(
                option.is_(None),
                AssistantTurn.conversation_id == active_conversation,
            ),
        )
    else:
        # New meeting cards are scoped even when an older client omits the
        # conversation parameter: omission means its default dialogue only.
        default_conversation = (
            select(AssistantConversation.id)
            .where(
                AssistantConversation.user_id == user_id,
                AssistantConversation.is_default.is_(True),
                AssistantConversation.deleted_at.is_(None),
            )
            .scalar_subquery()
        )
        statement = statement.where(
            or_(
                option.is_(None),
                AssistantTurn.conversation_id == default_conversation,
            )
        )
    row = await session.scalar(statement)
    if row is None:
        raise ProblemError(NOT_FOUND)
    return row


def expire_action(row: AssistantAction, exc: DomainError) -> None:
    row.transition(ActionState.EXPIRED)
    row.failure = exc.problem.model_dump(mode="json")


async def check_gallery_snapshot(
    session: AsyncSession, row: AssistantAction, owner: UUID, target: dict[str, Any]
) -> AssistantGalleryPreview:
    preview = AssistantGalleryPreview.model_validate(row.parameters["gallery"])
    if (
        target["version"] != row.target_version
        or await current_gallery(session, target, owner) != preview.before
    ):
        raise ProblemError(GALLERY_CHANGED)
    return preview


async def _check_confirmation_target(
    domain: MemberDomain, session: AsyncSession, row: AssistantAction
) -> None:
    if row.target_version is None:
        if row.operation == EDIT_LISTING:
            raise ProblemError(EDIT_STALE)
        if row.operation == ATTACH_PHOTO:
            raise ProblemError(CHANGED)
        if row.operation == EDIT_GALLERY:
            raise ProblemError(GALLERY_CHANGED)
        return
    lock = (
        domain.lock_resource if row.operation == BOOK_RESOURCE else domain.lock_listing
    )
    target = await lock(session, row.id, row.target_id)
    if row.operation == EDIT_GALLERY:
        await check_gallery_snapshot(session, row, domain.user_id, target)
    elif row.operation == EDIT_LISTING:
        current = editable_listing(target, domain.user_id)
        before = AssistantListingEditPreview.model_validate(
            row.parameters["listing_edit"]
        ).before
        if target["version"] != row.target_version or current != before:
            raise ProblemError(EDIT_STALE)
    elif target["version"] != row.target_version:
        raise as_domain_error(domain.request, ProblemError(CHANGED))


async def confirm_action(
    request: Request, session: AsyncSession, row: AssistantAction, principal: Principal
) -> None:
    domain = MemberDomain(request, principal.user_id)
    try:
        async with session.begin_nested():
            if (
                "meeting_size" in row.parameters
                and "meeting_option_id" not in row.parameters
            ):
                raise as_domain_error(request, ProblemError(CHANGED))
            await _check_confirmation_target(domain, session, row)
            is_photo = row.operation in PHOTO_OPERATIONS
            if row.operation in PHOTO_DRAFT_KINDS:
                await domain.queue_photo_draft(session, row)
            elif row.operation == ATTACH_PHOTO:
                await queue_attachment(
                    session, request.app.state.settings, principal.user_id, row
                )
            row.transition(ActionState.CONFIRMED)
            row.confirmed_at = clock.now()
            if not is_photo:
                await domain.execute(session, row)
            await session.flush()
    except ProblemError as error:
        exc = as_domain_error(request, error)
        expire_action(row, exc)
        raise exc from None
    except DomainError as exc:
        # SQLAlchemy expires attributes modified inside a rolled-back savepoint.
        # Refresh them before applying the action outcome outside the savepoint.
        await session.refresh(row)
        if exc.problem.code == CHANGED.code:
            expire_action(row, exc)
        else:
            row.transition(ActionState.CONFIRMED)
            row.confirmed_at = clock.now()
            row.transition(ActionState.FAILED)
            row.failure = exc.problem.model_dump(mode="json")
        raise
    else:
        if row.operation not in PHOTO_OPERATIONS:
            row.transition(ActionState.EXECUTED)
