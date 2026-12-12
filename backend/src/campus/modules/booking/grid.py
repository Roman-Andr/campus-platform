"""Generate fixed-duration slots from local opening hours."""

from datetime import UTC, date, datetime, time, timedelta
from typing import Annotated, NamedTuple
from uuid import UUID
from zoneinfo import ZoneInfo

from pydantic import BaseModel, Field, field_validator

from campus.core.db import NAME_MAX_LENGTH

MINUTES_PER_DAY = 24 * 60
MAX_MEETING_CAPACITY = 2**31 - 1


class OpeningHours(BaseModel):
    weekday: Annotated[int, Field(ge=0, le=6, description="Monday is 0.")]
    opens: Annotated[
        int,
        Field(ge=0, lt=MINUTES_PER_DAY, description="Minutes after local midnight."),
    ]
    closes: Annotated[
        int,
        Field(gt=0, le=MINUTES_PER_DAY, description="Minutes after local midnight."),
    ]


class Schedule(BaseModel):
    hours: list[OpeningHours] = Field(max_length=MINUTES_PER_DAY)
    slot_minutes: Annotated[int, Field(gt=0, le=MINUTES_PER_DAY)]
    consecutive_limit: Annotated[int, Field(gt=0, le=MINUTES_PER_DAY)]
    daily_limit: Annotated[int, Field(gt=0, le=MINUTES_PER_DAY)]


class ResourceSchedule(Schedule):
    city_id: Annotated[UUID, Field(description="Campus city whose time zone applies.")]
    dormitory_id: UUID | None = None
    faculty_id: UUID | None = None


class ResourceInput(ResourceSchedule):
    name_ru: Annotated[str, Field(min_length=1, max_length=NAME_MAX_LENGTH)]
    name_en: Annotated[str, Field(min_length=1, max_length=NAME_MAX_LENGTH)]
    description: str | None = None
    meeting_capacity: (
        Annotated[
            int,
            Field(strict=True, ge=0, le=MAX_MEETING_CAPACITY),
        ]
        | None
    ) = Field(
        default=None,
        description=(
            "Verified meeting-room seats. Leave unset for equipment or an "
            "unverified room; set null or zero to clear a previously saved value."
        ),
    )
    active: bool = True

    @field_validator("meeting_capacity")
    @classmethod
    def normalize_meeting_capacity(cls, value: int | None) -> int | None:
        return value or None


class Slot(NamedTuple):
    starts_at: datetime
    ends_at: datetime


def slots_for_day(
    hours: list[dict[str, int]], step: int, zone: ZoneInfo, day: date
) -> list[Slot]:
    midnight = datetime.combine(day, time.min)
    duration = timedelta(minutes=step)
    slots: set[Slot] = set()
    for window in hours:
        if window["weekday"] != day.weekday():
            continue
        for minute in range(window["opens"], window["closes"] - step + 1, step):
            local = midnight + timedelta(minutes=minute)
            for fold in (0, 1):
                start = local.replace(tzinfo=zone, fold=fold).astimezone(UTC)
                end = start + duration
                if (
                    start.astimezone(zone).replace(tzinfo=None) == local
                    and end.astimezone(zone).replace(tzinfo=None) == local + duration
                ):
                    slots.add(Slot(start, end))
    return sorted(slots)
