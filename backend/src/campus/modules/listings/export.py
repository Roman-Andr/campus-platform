"""Listings and participant-visible interaction history for data exports."""

from collections import defaultdict
from decimal import Decimal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import or_, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import joinedload, lazyload

from campus.core.data_export import register_export_section
from campus.core.web import Instant
from campus.modules.listings.api import LostAndFoundOutput
from campus.modules.listings.models import (
    Interaction,
    Listing,
    ListingEvent,
    SavedSearch,
)


class ListingRecord(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    kind: str
    title: str
    description: str
    exchange_terms: str | None
    status: str
    visibility: str
    audience: str
    category_id: UUID | None
    city_id: UUID
    faculty_id: UUID | None
    dormitory_id: UUID | None
    event_starts_at: Instant | None
    event_ends_at: Instant | None
    event_location: str | None
    event_capacity: int | None
    ride_destination: str | None = Field(
        default=None, exclude_if=lambda value: value is None
    )
    purchase_unit_price: Decimal | None
    purchase_min_units: int | None
    purchase_max_units: int | None
    created_at: Instant
    updated_at: Instant
    expires_at: Instant | None
    lost_and_found_details: LostAndFoundOutput | None = Field(
        default=None, exclude_if=lambda value: value is None
    )


class InteractionRecord(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    listing_id: UUID
    status: str
    stage: str | None
    units: int | None
    created_at: Instant
    updated_at: Instant
    completed_at: Instant | None


class EventRecord(BaseModel):
    action: str
    actor_id: UUID | None
    at: Instant
    previous_status: str | None
    status: str
    stage: str | None
    reason: str | None
    via_assistant: bool
    offline_qr: bool


class InteractionWithHistory(InteractionRecord):
    claim_description: str | None = Field(
        default=None, exclude_if=lambda value: value is None
    )
    chronology: list[EventRecord]


@register_export_section("listings", list[ListingRecord])
async def export_listings(session: AsyncSession, user_id: UUID) -> list[ListingRecord]:
    rows = await session.scalars(
        select(Listing)
        .options(
            lazyload("*"), joinedload(Listing.lost_and_found), joinedload(Listing.ride)
        )
        .where(Listing.author_id == user_id)
        .order_by(Listing.id)
    )
    return [ListingRecord.model_validate(row) for row in rows]


class SavedSearchRecord(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    # Export redaction can replace a short address with a longer marker.
    name: str
    filters: dict[str, str | None]


@register_export_section("saved_searches", list[SavedSearchRecord])
async def export_saved_searches(
    session: AsyncSession, user_id: UUID
) -> list[SavedSearchRecord]:
    rows = await session.scalars(
        select(SavedSearch)
        .where(SavedSearch.user_id == user_id)
        .order_by(SavedSearch.id)
    )
    return [SavedSearchRecord.model_validate(row) for row in rows]


@register_export_section("interactions", list[InteractionWithHistory])
async def export_interactions(
    session: AsyncSession, user_id: UUID
) -> list[InteractionWithHistory]:
    participation = (
        select(Interaction.id)
        .join(Listing, Listing.id == Interaction.listing_id)
        .where(or_(Listing.author_id == user_id, Interaction.participant_id == user_id))
    )
    events = await session.scalars(
        select(ListingEvent)
        .where(ListingEvent.interaction_id.in_(participation))
        .order_by(ListingEvent.created_at, ListingEvent.id)
    )
    chronology: dict[UUID | None, list[EventRecord]] = defaultdict(list)
    for event in events:
        chronology[event.interaction_id].append(
            EventRecord(
                action=event.action,
                actor_id=event.actor_id,
                at=event.created_at,
                previous_status=event.previous_status,
                status=event.status,
                stage=event.stage,
                reason=event.reason if event.actor_id == user_id else None,
                via_assistant=event.via_assistant,
                offline_qr=event.offline_qr,
            )
        )
    rows = await session.scalars(
        select(Interaction)
        .options(lazyload("*"))
        .where(Interaction.id.in_(participation))
        .order_by(Interaction.id)
    )
    return [
        InteractionWithHistory(
            **InteractionRecord.model_validate(row).model_dump(),
            claim_description=row.claim_description
            if row.participant_id == user_id
            else None,
            chronology=chronology.get(row.id, []),
        )
        for row in rows
    ]
