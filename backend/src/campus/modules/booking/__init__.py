"""Resource booking public interface."""

from campus.modules.booking.api import router
from campus.modules.booking.calendar import CalendarBooking, calendar_bookings
from campus.modules.booking.models import (
    BookedSlot,
    Booking,
    QueueEvent,
    Resource,
    SlotQueueEntry,
)
from campus.modules.booking.service import owned_bookings, resource_and_zone

__all__ = [
    "BookedSlot",
    "Booking",
    "CalendarBooking",
    "QueueEvent",
    "Resource",
    "SlotQueueEntry",
    "calendar_bookings",
    "owned_bookings",
    "resource_and_zone",
    "router",
]
