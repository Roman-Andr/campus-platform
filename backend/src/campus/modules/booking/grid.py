"""Generate fixed-duration slots from local opening hours."""

from datetime import UTC, date, datetime, time, timedelta
from typing import Annotated, NamedTuple, Self
from uuid import UUID
from zoneinfo import ZoneInfo

from pydantic import BaseModel, Field, model_validator

from campus.core.db import NAME_MAX_LENGTH

MINUTES_PER_DAY = 24 * 60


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


class ResourceInput(Schedule):
    city_id: Annotated[UUID, Field(description="Campus city whose time zone applies.")]
    dormitory_id: UUID | None = None
    faculty_id: UUID | None = None
    name_ru: Annotated[str, Field(min_length=1, max_length=NAME_MAX_LENGTH)]
    name_en: Annotated[str, Field(min_length=1, max_length=NAME_MAX_LENGTH)]
    active: bool = True

    @model_validator(mode="after")
    def validate_resource(self) -> Self:
        if self.dormitory_id is not None and self.faculty_id is not None:
            raise ValueError("Choose at most one area.")
        if self.consecutive_limit > self.daily_limit:
            raise ValueError("The consecutive limit cannot exceed the daily limit.")
        previous: OpeningHours | None = None
        for window in sorted(self.hours, key=lambda item: (item.weekday, item.opens)):
            if window.closes - window.opens < self.slot_minutes:
                raise ValueError("An opening window must fit at least one slot.")
            if (
                previous
                and previous.weekday == window.weekday
                and previous.closes > window.opens
            ):
                raise ValueError("Opening windows cannot overlap.")
            previous = window
        return self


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
