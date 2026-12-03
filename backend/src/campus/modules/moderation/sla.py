"""Target times for moderation queues, evaluated at read time."""

from datetime import datetime, timedelta
from typing import Self

from pydantic import BaseModel

from campus.core.web import Instant


class ReviewTiming(BaseModel):
    deadline_at: Instant | None = None
    overdue: bool = False
    reaction_time_seconds: float | None = None

    def with_timing(
        self,
        started_at: datetime,
        decided_at: datetime | None,
        target: timedelta,
        now: datetime,
    ) -> Self:
        deadline = started_at + target
        return self.model_copy(
            update={
                "deadline_at": deadline,
                "overdue": decided_at is None and now > deadline,
                "reaction_time_seconds": (
                    max(0.0, (decided_at - started_at).total_seconds())
                    if decided_at is not None
                    else None
                ),
            }
        )
