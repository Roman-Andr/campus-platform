"""Transactional notification event producer."""

from typing import Any
from uuid import UUID

from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.i18n import N_, translate
from campus.core.outbox import add_message

WEEKLY_DIGEST = "campus.weekly_digest"
SAVED_SEARCH_MATCHES = "listing.saved_search"
PAGE_PUBLISHED = "page.published"

LISTING_CHANGED = N_("There is an update to your listing.")
HELP_EXECUTOR_SELECTED = N_("You were selected to help with the request.")
CHAT_MESSAGE_RECEIVED = N_("You have a new chat message.")
LISTING_CANCELLED = N_("The author cancelled the listing: {reason}")
LISTING_WAITLIST_JOINED = N_("Someone joined the queue of your listing.")
LISTING_WAITLIST_CLEARED = N_("The listing is closed; you are no longer in its queue.")
LISTING_WAITLIST_OPEN = N_("Places are open to everyone; book now.")
LISTING_OFFER = N_(
    "A place in the queue is available for you. Confirm it before the timer ends."
)
LISTING_OFFER_EXPIRED = N_("Your place offer has expired.")
PURCHASE_CONDITIONS_CHANGED = N_("The conditions of the purchase have changed.")
PURCHASE_FIXED = N_("The purchase composition is fixed.")
PURCHASE_CANCELLED = N_("The purchase is cancelled.")
PURCHASE_CANCELLED_BY_AUTHOR = N_("The organiser cancelled the purchase: {reason}")
PURCHASE_REMINDER = N_("The collection of the purchase ends soon.")
PURCHASE_WITHDRAWAL_REQUESTED = N_("A participant asks to leave the purchase.")
PURCHASE_WITHDRAWAL_DECIDED = N_("The organiser has decided on your request to leave.")
PAYMENT_CLAIMED = N_("A participant marked their share of the purchase as paid.")
PAYMENT_CONFIRMED = N_("The organiser confirmed your payment.")
PAYMENT_REJECTED = N_("The organiser rejected your payment mark.")
PAYMENT_DECIDED = N_("The moderator decided the payment dispute.")
DISPUTE_OPENED = N_("A dispute about your interaction was opened.")
DISPUTE_RESOLVED = N_("The moderator decided the dispute.")
CONTENT_HIDDEN = N_("Your content is hidden until a moderator reviews the complaints.")
CONTENT_RESTORED = N_("The moderator restored your hidden content.")

# Important notifications are not grouped and pass through quiet hours (#88).
IMPORTANT_TYPES = frozenset(
    {
        "listing.offer",
        "booking.offer",
        "booking.reminder",
        "listing.meeting.reminder",
        "listing.purchase.payment",
        "moderation.decided",
        "moderation.hidden",
        "identity.affiliation_revoked",
    }
)


def notify(  # noqa: PLR0913 - public producer contract
    session: AsyncSession,
    recipients: set[UUID],
    notification_type: str,
    params: dict[str, Any],
    message: str = LISTING_CHANGED,
    *,
    event_id: UUID | None = None,
    message_params: dict[str, Any] | None = None,
    important: bool = False,
) -> None:
    """Enqueue a notification in the caller's transaction, without delivery.

    ``message`` is an English message ID marked with :func:`N_`; the
    catalog of every supported locale is stored with the message, so the
    delivery stage can render it in the language of the recipient.
    """
    add_message(
        session,
        "notifications.send",
        {
            "occurred_at": clock.now().isoformat(),
            "event_id": str(event_id) if event_id else None,
            "recipients": sorted(str(value) for value in recipients),
            "type": notification_type,
            "important": important or notification_type in IMPORTANT_TYPES,
            "params": params,
            "text": {
                locale: translate(message, locale, **(message_params or {}))
                for locale in ("ru", "en")
            },
        },
    )
