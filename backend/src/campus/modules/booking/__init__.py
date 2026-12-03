"""Resource booking public interface."""

from campus.modules.booking.api import router
from campus.modules.booking.models import (
    BookedSlot,
    Booking,
    QueueEvent,
    Resource,
    SlotQueueEntry,
)
from campus.modules.booking.service import resource_and_zone

__all__ = [
    "BookedSlot",
    "Booking",
    "QueueEvent",
    "Resource",
    "SlotQueueEntry",
    "resource_and_zone",
    "router",
]
