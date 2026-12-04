"""Weekly campus digests."""

from campus.modules.weekly_digest.api import router, unsubscribe_router
from campus.modules.weekly_digest.schedule import register_weekly_digest_schedule

__all__ = ["register_weekly_digest_schedule", "router", "unsubscribe_router"]
