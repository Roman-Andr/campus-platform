"""Complaint targets: the typed extension point of the complaint domain (#91).

Each :class:`ComplaintTargetType` has one :class:`ComplaintTarget` adapter
that loads the object *as the complainant sees it*: an object the
complainant cannot read is a plain 404, so a complaint never reveals that a
hidden listing, a foreign chat message or an unpublished review exists.
The adapter also reports the content author, the dormitory or faculty the
content is published to (for the headman's own-area hiding) and whether
the content can be hidden until a decision.

Hiding is reversible and keeps the content: a listing is held with its
previous status, a review keeps its text and rating. Chat messages and
profiles are not hidden: a message is private correspondence whose
evidence is the immutable snapshot attached to the complaint, and a
profile is restricted by the measures of #93. Their cases still move to
the head of the queue once the weights reach the threshold.

Modules 16 and 20 add their publications and comments by extending
:class:`ComplaintTargetType` (with a check constraint migration) and
registering an adapter with :func:`register_target`.
"""

from dataclasses import dataclass
from uuid import UUID

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Settings
from campus.core.web import ProblemError
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import User
from campus.modules.listings import (
    ListingStatus,
    Visibility,
    hold,
    locked,
    readable,
    release,
)
from campus.modules.moderation.models import ComplaintTargetType


@dataclass(frozen=True, slots=True)
class TargetInfo:
    """What the complaint domain needs to know about one target."""

    author_id: UUID
    dormitory_id: UUID | None = None
    faculty_id: UUID | None = None
    hideable: bool = False


class ComplaintTarget:
    """Adapter of one target type; the base hides nothing."""

    async def resolve(
        self, session: AsyncSession, target_id: UUID, reporter: User, settings: Settings
    ) -> TargetInfo:
        """The target as ``reporter`` reads it, or a 404 problem."""
        raise NotImplementedError

    async def hide(
        self,
        session: AsyncSession,
        target_id: UUID,
        actor_id: UUID | None,
        reason: str,
    ) -> bool:
        """Hide the content until a decision; ``False`` when nothing changed."""
        del session, target_id, actor_id, reason
        return False

    async def restore(
        self, session: AsyncSession, target_id: UUID, actor_id: UUID
    ) -> bool:
        """Undo :meth:`hide` after a dismissing decision."""
        del session, target_id, actor_id
        return False


def _area(
    visibility: str, dormitory_id: UUID | None, faculty_id: UUID | None
) -> dict[str, UUID | None]:
    if visibility == Visibility.DORMITORY:
        return {"dormitory_id": dormitory_id}
    if visibility == Visibility.FACULTY:
        return {"faculty_id": faculty_id}
    return {}


class ListingTarget(ComplaintTarget):
    """Every kind of the feed aggregate, informational publications included.

    The area is the dormitory or faculty the listing is published to; a
    city-wide listing has no area, so a headman's complaint about it has
    the ordinary weighted effect.
    """

    async def resolve(
        self, session: AsyncSession, target_id: UUID, reporter: User, settings: Settings
    ) -> TargetInfo:
        del settings
        listing = await readable(session, target_id, reporter)
        if listing.status == ListingStatus.DRAFT:
            raise ProblemError(NOT_FOUND)
        return TargetInfo(
            author_id=listing.author_id,
            hideable=True,
            **_area(listing.visibility, listing.dormitory_id, listing.faculty_id),
        )

    async def hide(
        self,
        session: AsyncSession,
        target_id: UUID,
        actor_id: UUID | None,
        reason: str,
    ) -> bool:
        listing = await locked(session, target_id)
        return hold(session, listing, actor_id, reason)

    async def restore(
        self, session: AsyncSession, target_id: UUID, actor_id: UUID
    ) -> bool:
        listing = await locked(session, target_id)
        return release(session, listing, actor_id)


class MessageTarget(ComplaintTarget):
    """A chat message of a chat the complainant is an active member of.

    A deleted message stays reportable while its hidden revision is kept
    (30 days by default); the snapshot copies that revision.
    """

    async def resolve(
        self, session: AsyncSession, target_id: UUID, reporter: User, settings: Settings
    ) -> TargetInfo:
        from campus.modules.chat import (  # noqa: PLC0415 - chat builds on listings
            ChatMessageHistory,
            require_membership,
        )

        message = await session.scalar(
            select(ChatMessageHistory).where(ChatMessageHistory.id == target_id)
        )
        if message is None:
            raise ProblemError(NOT_FOUND)
        await require_membership(session, message.chat_id, reporter.id)
        if (
            message.deleted_at is not None
            and message.deleted_at
            <= clock.now() - settings.chat_message_version_retention
        ):
            raise ProblemError(NOT_FOUND)
        return TargetInfo(author_id=message.sender_id)


class ReviewTarget(ComplaintTarget):
    """A published review that is not hidden: what every signed-in user reads.

    Hiding keeps the rating, tags and text; the profile aggregates of the
    addressee are rebuilt, because a hidden review is not counted.
    """

    async def resolve(
        self, session: AsyncSession, target_id: UUID, reporter: User, settings: Settings
    ) -> TargetInfo:
        del reporter, settings
        from campus.modules.reputation import Review  # noqa: PLC0415

        review = await session.get(Review, target_id)
        if review is None or review.published_at is None or review.hidden_at:
            raise ProblemError(NOT_FOUND)
        return TargetInfo(author_id=review.author_id, hideable=True)

    async def hide(
        self,
        session: AsyncSession,
        target_id: UUID,
        actor_id: UUID | None,
        reason: str,
    ) -> bool:
        del reason
        from campus.modules.reputation import (  # noqa: PLC0415
            Review,
            queue_profile_refresh,
        )

        review = await session.scalar(
            select(Review).where(Review.id == target_id).with_for_update(of=Review)
        )
        if review is None or review.hidden_at is not None:
            return False
        review.hidden_at = clock.now()
        review.hidden_by_id = actor_id
        queue_profile_refresh(session, {review.subject_id})
        return True

    async def restore(
        self, session: AsyncSession, target_id: UUID, actor_id: UUID
    ) -> bool:
        del actor_id
        from campus.modules.reputation import (  # noqa: PLC0415
            Review,
            queue_profile_refresh,
        )

        review = await session.scalar(
            select(Review).where(Review.id == target_id).with_for_update(of=Review)
        )
        if review is None or review.hidden_at is None:
            return False
        review.hidden_at = None
        review.hidden_by_id = None
        queue_profile_refresh(session, {review.subject_id})
        return True


class ProfileTarget(ComplaintTarget):
    """A user profile: every signed-in user may read and report one."""

    async def resolve(
        self, session: AsyncSession, target_id: UUID, reporter: User, settings: Settings
    ) -> TargetInfo:
        del reporter, settings
        user = await session.get(User, target_id)
        if user is None:
            raise ProblemError(NOT_FOUND)
        return TargetInfo(author_id=user.id)


TARGETS: dict[str, ComplaintTarget] = {
    ComplaintTargetType.LISTING.value: ListingTarget(),
    ComplaintTargetType.MESSAGE.value: MessageTarget(),
    ComplaintTargetType.REVIEW.value: ReviewTarget(),
    ComplaintTargetType.PROFILE.value: ProfileTarget(),
}


def register_target(target_type: ComplaintTargetType, adapter: ComplaintTarget) -> None:
    """Register the adapter of a new target type (modules 16 and 20)."""
    TARGETS[target_type.value] = adapter


def target_adapter(target_type: str) -> ComplaintTarget:
    return TARGETS[target_type]
