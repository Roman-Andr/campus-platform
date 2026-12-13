"""Verified meeting room selection; ordinary resources remain independent."""

from datetime import date, datetime, timedelta
from typing import Annotated, Self
from uuid import UUID
from zoneinfo import ZoneInfo

from pydantic import BaseModel, Field, field_validator, model_validator

from campus.core.i18n import N_
from campus.core.web import ProblemType
from campus.core.web.datetimes import Instant
from campus.modules.booking.grid import MAX_MEETING_CAPACITY, MINUTES_PER_DAY, Slot
from campus.modules.booking.models import Resource

MEETING_ROOM_UNAVAILABLE = ProblemType(
    "booking_meeting_room_unavailable",
    409,
    N_("This room is not available for a meeting of this size."),
    N_("Choose another verified room from the meeting options."),
)
MEETING_OPTION_LIMIT = 3


class MeetingSearch(BaseModel):
    group_size: Annotated[int, Field(ge=1, le=MAX_MEETING_CAPACITY)]
    day: Annotated[
        str,
        Field(description="Local campus date in YYYY-MM-DD, today, or tomorrow."),
    ]
    after_minute: Annotated[
        int,
        Field(
            ge=0,
            lt=MINUTES_PER_DAY,
            description="Earliest local start, minutes after midnight.",
        ),
    ] = 0
    before_minute: Annotated[
        int,
        Field(
            gt=0,
            le=MINUTES_PER_DAY,
            description="Latest local end, minutes after midnight.",
        ),
    ] = MINUTES_PER_DAY
    duration_minutes: (
        Annotated[
            int,
            Field(
                ge=1,
                le=MINUTES_PER_DAY,
                description="Exact duration; omit to use one room slot.",
            ),
        ]
        | None
    ) = None

    @field_validator("day")
    @classmethod
    def supported_day(cls, value: str) -> str:
        if (
            value not in {"today", "tomorrow"}
            and date.fromisoformat(value).isoformat() != value
        ):
            raise ValueError("Expected YYYY-MM-DD, today, or tomorrow")
        return value

    @model_validator(mode="after")
    def time_order(self) -> Self:
        if self.after_minute >= self.before_minute:
            raise ValueError("The latest end must be later than the earliest start")
        return self

    def local_day(self, now: datetime, zone: ZoneInfo) -> date:
        if self.day in {"today", "tomorrow"}:
            return now.astimezone(zone).date() + timedelta(days=self.day == "tomorrow")
        return date.fromisoformat(self.day)

    def slot_count(self, resource: Resource) -> int:
        if self.duration_minutes is None:
            return 1
        count, remainder = divmod(self.duration_minutes, resource.slot_minutes)
        return 0 if remainder else count

    def within(self, selection: list[Slot], zone: ZoneInfo) -> bool:
        starts = selection[0].starts_at.astimezone(zone)
        ends = selection[-1].ends_at.astimezone(zone)
        start = starts.hour * 60 + starts.minute
        end = ends.hour * 60 + ends.minute
        if ends.date() != starts.date():
            if end != 0:
                return False
            end = MINUTES_PER_DAY
        return start >= self.after_minute and end <= self.before_minute


class MeetingOption(BaseModel):
    resource_id: UUID
    resource_name: str
    timezone: str
    meeting_capacity: int
    group_size: int
    resource_version: int
    starts_at: Instant
    ends_at: Instant
    slot_count: int


class MeetingOptions(BaseModel):
    items: list[MeetingOption]
    truncated: bool = False


def shared_room(resource: Resource, campus_id: UUID | None, group_size: int) -> bool:
    """Invitees do not need the owner's booking or private area affiliation."""
    return (
        resource.city_id == campus_id
        and resource.dormitory_id is None
        and resource.faculty_id is None
        and resource.meeting_capacity is not None
        and resource.meeting_capacity >= group_size
    )
