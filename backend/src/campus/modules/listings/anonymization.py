"""Keep interaction history while retiring an anonymized account's content."""

from uuid import UUID

from sqlalchemy import delete, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.anonymization import AccountAnonymized, on_account_anonymized
from campus.core.deadlines import cancel_deadline
from campus.modules.listings.indexing import delete_embeddings
from campus.modules.listings.models import (
    Favorite,
    Interaction,
    InteractionStatus,
    Listing,
    ListingStatus,
    PurchaseStage,
    SavedSearch,
    WaitlistEntry,
    WaitlistStatus,
)
from campus.modules.listings.service import (
    _cancel_unfinished_for_moderation,
    _remove_sanctioned_waitlist,
    append_event,
    cancel_purchase,
    cancel_purchase_share,
    clear_waitlist,
    offer_next,
    offer_timing,
    sync_group_chat,
)

DELETION_REASON = "account_deleted"


async def lock_deletion_listings(session: AsyncSession, user_id: UUID) -> list[Listing]:
    """Lock roots before checking obligations, including past disputes."""
    return list(
        await session.scalars(
            select(Listing)
            .where(
                or_(
                    Listing.author_id == user_id,
                    select(Interaction.id)
                    .where(
                        Interaction.listing_id == Listing.id,
                        Interaction.participant_id == user_id,
                    )
                    .exists(),
                    select(WaitlistEntry.id)
                    .where(
                        WaitlistEntry.listing_id == Listing.id,
                        WaitlistEntry.participant_id == user_id,
                        WaitlistEntry.status.in_(
                            (WaitlistStatus.WAITING, WaitlistStatus.OFFERED)
                        ),
                    )
                    .exists(),
                )
            )
            .order_by(Listing.id)
            .with_for_update(of=Listing)
        )
    )


@on_account_anonymized
async def retire_listings(session: AsyncSession, event: AccountAnonymized) -> None:
    await session.execute(delete(Favorite).where(Favorite.user_id == event.user_id))
    await session.execute(
        delete(SavedSearch).where(SavedSearch.user_id == event.user_id)
    )
    for listing in await lock_deletion_listings(session, event.user_id):
        owner = listing.author_id == event.user_id
        if owner:
            # Hide before transitions, so releasing a slot cannot create an offer.
            previous = listing.status
            listing.status = ListingStatus.HIDDEN
            listing.held_status = None
            listing.purged_at = clock.now()
            listing.version += 1
            append_event(session, listing, None, DELETION_REASON, previous)
            await clear_waitlist(session, listing, DELETION_REASON)
            await cancel_deadline(session, f"listing:{listing.id}")
        elif await _remove_sanctioned_waitlist(
            session, listing, event.user_id, DELETION_REASON
        ):
            timeout, open_all_before = offer_timing(event.settings)
            await offer_next(
                session, listing, offer_timeout=timeout, open_all_before=open_all_before
            )

        query = select(Interaction).where(
            Interaction.listing_id == listing.id,
            Interaction.status.in_(
                (InteractionStatus.PENDING, InteractionStatus.ACCEPTED)
            ),
        )
        if not owner:
            query = query.where(Interaction.participant_id == event.user_id)
        unfinished = list(await session.scalars(query.order_by(Interaction.id)))
        if listing.kind == "purchase":
            if owner and listing.purchase_stage in (
                PurchaseStage.COLLECTING,
                PurchaseStage.FIXED,
            ):
                # The obligation check has ruled out marked payments awaiting
                # delivery. Historical marks on delivered shares are retained.
                await cancel_purchase(
                    session, listing, DELETION_REASON, account_deletion=True
                )
            elif not owner:
                for interaction in unfinished:
                    await cancel_purchase_share(
                        session,
                        listing,
                        interaction,
                        event.settings,
                        sanction_reason=DELETION_REASON,
                    )
        else:
            await _cancel_unfinished_for_moderation(
                session, listing, unfinished, DELETION_REASON, event.settings
            )
        if owner:
            listing.status = ListingStatus.HIDDEN
            listing.archived_at = None
            listing.title = "Deleted listing"
            await delete_embeddings(session, listing.id)
            listing.description = ""
            listing.clear_service_details()
            listing.pinned_until = None
            listing.hidden_reason = None
            listing.author_dormitory_id = None
            listing.moderation_decision_id = None
            await sync_group_chat(session, listing)
