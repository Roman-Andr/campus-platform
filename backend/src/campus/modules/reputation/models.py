"""Persistent state of QR confirmation and device signing keys."""

from datetime import datetime
from enum import StrEnum
from uuid import UUID

from sqlalchemy import (
    CheckConstraint,
    Float,
    ForeignKey,
    Index,
    LargeBinary,
    String,
    Text,
    UniqueConstraint,
    text,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column, relationship

from campus.core import clock
from campus.core.db import Base, Entity
from campus.modules.identity import User


class DeviceKey(Entity):
    """An Ed25519 public key registered by one device session.

    The private key never leaves the device. A replacement registration
    revokes the previous key, and a partial unique index keeps at most one
    active key per session. Revoked rows stay for the audit trail and for
    offline codes issued before revocation.
    """

    __tablename__ = "reputation_device_key"
    __table_args__ = (
        CheckConstraint("octet_length(public_key) = 32", name="public_key_length"),
        UniqueConstraint("public_key"),
        Index(
            "uq_reputation_device_key_session_active",
            "session_id",
            unique=True,
            postgresql_where=text("revoked_at IS NULL"),
        ),
        Index("ix_reputation_device_key_user", "user_id", "created_at"),
    )

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE")
    )
    session_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_session.id", ondelete="CASCADE")
    )
    public_key: Mapped[bytes] = mapped_column(LargeBinary(32))
    revoked_at: Mapped[datetime | None]
    invalidated_by_recovery: Mapped[bool] = mapped_column(server_default=text("false"))


class QrMode(StrEnum):
    """How a confirmation code reached the server."""

    ONLINE = "online"
    OFFLINE = "offline"


class QrScan(Entity):
    """A successfully used online or offline QR code.

    The row is inserted in the same transaction as the completion. Its
    unique nonce makes a code single-use; the signature and the participant
    checks are performed before the row is written. Only successful scans
    are stored, so a rejected request leaves no journal entry either.

    An offline code also carries a device-generated ``confirmation_id``.
    It is unique, so a retry after the idempotency key expires can report
    that the scan already succeeded. An altered payload reusing the id is
    rejected. ``payload_hash`` makes that
    comparison exact.
    """

    __tablename__ = "reputation_qr_scan"
    __table_args__ = (
        CheckConstraint("presenter_id <> scanner_id", name="distinct_participants"),
        # ``completed`` finishes the interaction; ``stage_advanced`` records a
        # loan handover, which keeps the interaction accepted for its return.
        CheckConstraint("result IN ('completed','stage_advanced')", name="result"),
        CheckConstraint("mode IN ('online','offline')", name="mode"),
        CheckConstraint(
            "(mode = 'offline') = (confirmation_id IS NOT NULL)"
            " AND (mode = 'offline') = (payload_hash IS NOT NULL)",
            name="offline_fields",
        ),
        UniqueConstraint("nonce"),
        UniqueConstraint("confirmation_id"),
        Index("ix_reputation_qr_scan_interaction", "interaction_id", "created_at"),
    )

    listing_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing.id", ondelete="CASCADE")
    )
    interaction_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing_interaction.id", ondelete="CASCADE")
    )
    device_key_id: Mapped[UUID] = mapped_column(
        ForeignKey("reputation_device_key.id", ondelete="RESTRICT")
    )
    presenter_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    scanner_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    nonce: Mapped[UUID]
    issued_at: Mapped[datetime]
    received_at: Mapped[datetime] = mapped_column(default=clock.now)
    mode: Mapped[str] = mapped_column(String(8), default=QrMode.ONLINE.value)
    confirmation_id: Mapped[UUID | None]
    payload_hash: Mapped[str | None] = mapped_column(String(64))
    result: Mapped[str] = mapped_column(String(16), default="completed")


class ConfirmationCode(Entity):
    """One presenter's six-digit code and action for an interaction.

    Reissue preserves the row's attempt counter. The sum across both rows
    limits guesses on the interaction. Only a keyed hash of the code is stored.
    """

    __tablename__ = "reputation_confirmation_code"
    __table_args__ = (
        CheckConstraint("attempts >= 0", name="attempts"),
        CheckConstraint("char_length(code_hash) = 64", name="code_hash"),
        CheckConstraint("expires_at > issued_at", name="validity"),
        CheckConstraint(
            "action IN ('complete','loan_handover','loan_return')", name="action"
        ),
        UniqueConstraint(
            "interaction_id",
            "presenter_id",
            name="uq_reputation_confirmation_code_interaction_presenter",
        ),
    )

    listing_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing.id", ondelete="CASCADE")
    )
    interaction_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing_interaction.id", ondelete="CASCADE")
    )
    presenter_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    action: Mapped[str] = mapped_column(String(16))
    code_hash: Mapped[str] = mapped_column(String(64))
    issued_at: Mapped[datetime]
    expires_at: Mapped[datetime]
    attempts: Mapped[int] = mapped_column(default=0)
    consumed_at: Mapped[datetime | None]


class NoShowKind(StrEnum):
    """Where a no-show of one participant comes from.

    ``PERSONAL`` is an allegation of one participant against the other about
    an agreed meeting; ``EVENT_AUTO`` is the automatic penalty of a
    registered participant the organiser did not mark; ``EVENT_VOTE`` is the
    penalty of an event organiser after at least a third of the registered
    participants said the event did not take place.
    """

    PERSONAL = "personal"
    EVENT_AUTO = "event_auto"
    EVENT_VOTE = "event_vote"


class NoShowStatus(StrEnum):
    """Whether a no-show counts, is suspended by a dispute or was removed."""

    COUNTED = "counted"
    DISPUTED = "disputed"
    REMOVED = "removed"


class NoShowMark(Entity):
    """One no-show charged to one participant.

    A personal mark names the reporting participant and its reason; an
    automatic or vote-based mark has no reporter and no free text. Mutual
    personal marks are suspended together (``disputed``) and are counted
    again only by the moderator decision in #94. A valid late QR or a later
    "the event did not take place" vote removes a mark instead of deleting
    it, so the chronology and the audit trail stay complete.
    """

    __tablename__ = "reputation_no_show"
    __table_args__ = (
        CheckConstraint("kind IN ('personal','event_auto','event_vote')", name="kind"),
        CheckConstraint("status IN ('counted','disputed','removed')", name="status"),
        CheckConstraint(
            "(kind = 'personal') = (reason IS NOT NULL)", name="reason_presence"
        ),
        CheckConstraint(
            "reason IS NULL OR char_length(reason) > 0", name="reason_not_empty"
        ),
        CheckConstraint(
            "reporter_id IS NULL OR reporter_id <> subject_id", name="distinct_people"
        ),
        CheckConstraint(
            "(interaction_id IS NULL) = (kind = 'event_vote')", name="mark_scope"
        ),
        CheckConstraint(
            "(status = 'disputed') = (disputed_at IS NOT NULL)",
            name="dispute_time",
        ),
        CheckConstraint(
            "(status = 'removed') = (removed_at IS NOT NULL)", name="removal_time"
        ),
        Index(
            "uq_reputation_no_show_interaction_subject",
            "interaction_id",
            "subject_id",
            unique=True,
            postgresql_where=text("interaction_id IS NOT NULL"),
        ),
        Index(
            "uq_reputation_no_show_event_subject",
            "listing_id",
            "subject_id",
            unique=True,
            postgresql_where=text("interaction_id IS NULL"),
        ),
        Index("ix_reputation_no_show_subject", "subject_id", "status", "created_at"),
        Index("ix_reputation_no_show_listing", "listing_id", "created_at"),
    )

    listing_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing.id", ondelete="CASCADE")
    )
    # The signup of the charged participant; NULL for a vote against the
    # organiser of an event, who has no signup.
    interaction_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("listing_interaction.id", ondelete="CASCADE")
    )
    # The participant who marked the other one; NULL for automatic rules.
    reporter_id: Mapped[UUID | None] = mapped_column(ForeignKey("identity_user.id"))
    # The participant the no-show is charged to.
    subject_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    kind: Mapped[str] = mapped_column(String(16), default=NoShowKind.PERSONAL)
    status: Mapped[str] = mapped_column(String(16), default=NoShowStatus.COUNTED)
    reason: Mapped[str | None] = mapped_column(Text)
    disputed_at: Mapped[datetime | None]
    removed_at: Mapped[datetime | None]
    removed_by_id: Mapped[UUID | None] = mapped_column(ForeignKey("identity_user.id"))


class EventNoShowVote(Entity):
    """One registered participant's vote that an event did not take place.

    The unique (listing, voter) key makes a repeated vote a no-op: only the
    number of distinct voters matters for the third-of-registrations
    threshold.
    """

    __tablename__ = "reputation_event_no_show_vote"
    __table_args__ = (
        UniqueConstraint("listing_id", "voter_id"),
        Index("ix_reputation_event_no_show_vote_listing", "listing_id", "created_at"),
    )

    listing_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing.id", ondelete="CASCADE")
    )
    interaction_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing_interaction.id", ondelete="CASCADE")
    )
    voter_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    reason: Mapped[str | None] = mapped_column(Text)


class AttendanceRecord(Entity):
    """A participant marked present at an event by one of the two modes.

    One row per (event, participant): marking again updates the row instead
    of adding a duplicate, and removing a mark is soft, so the organiser's
    list and the future no-show logic still see the latest state. The
    ``interaction_id`` names the signup that was active when the mark was
    taken; a cancelled signup is not a registration any more.
    """

    __tablename__ = "reputation_attendance"
    __table_args__ = (
        CheckConstraint("method IN ('self', 'scan')", name="method"),
        CheckConstraint(
            "(removed_at IS NULL AND removed_by_id IS NULL) OR "
            "(removed_at IS NOT NULL AND removed_by_id IS NOT NULL)",
            name="removal_complete",
        ),
        UniqueConstraint("listing_id", "participant_id"),
        Index("ix_reputation_attendance_listing", "listing_id", "marked_at", "id"),
    )

    listing_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing.id", ondelete="CASCADE")
    )
    participant_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    participant: Mapped[User] = relationship(
        lazy="joined", innerjoin=True, foreign_keys=[participant_id]
    )
    interaction_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing_interaction.id", ondelete="CASCADE")
    )
    # How the mark was taken; the event's current mode is read from the listing.
    method: Mapped[str] = mapped_column(String(8))
    marked_at: Mapped[datetime]
    marked_by_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    removed_at: Mapped[datetime | None]
    removed_by_id: Mapped[UUID | None] = mapped_column(ForeignKey("identity_user.id"))

    @property
    def active(self) -> bool:
        return self.removed_at is None

    @property
    def participant_name(self) -> str:
        return f"{self.participant.first_name} {self.participant.last_name}"


# Scenarios whose participants review each other (specification 5.1.1,
# module 5, item 6). A publication, a trip and a find have no reviews.
REVIEW_KINDS = frozenset(
    {"giveaway", "exchange", "loan", "skill", "help", "purchase", "event"}
)


class Review(Entity):
    """One review of one side of a completed interaction.

    An interaction gives at most one review per author and subject: a
    partial unique index on ``(interaction_id, author_id)`` for every kind
    but a purchase, whose pair is the organiser and one participant of the
    whole listing, so its key is ``(listing_id, author_id, subject_id)``.

    ``reveal_at`` is the end of the 14-day window counted from the
    completion; ``published_at`` is set when the review becomes readable
    (both reviews exist or the window closed) and stays empty until then.
    An event review is one-way and is published at once. A review hidden by
    a moderator keeps its rating, tags and text for the recalculations of
    #64 and is filtered out of every public read by ``hidden_at``.
    """

    __tablename__ = "reputation_review"
    __table_args__ = (
        CheckConstraint(
            "kind IN ('giveaway','exchange','loan','skill','help','purchase','event')",
            name="kind",
        ),
        CheckConstraint("rating BETWEEN 1 AND 5", name="rating"),
        CheckConstraint("author_id <> subject_id", name="distinct_people"),
        CheckConstraint("text IS NULL OR char_length(text) > 0", name="text_not_empty"),
        # The weighted automatic hiding of #91 has no actor, so only an
        # actor without a hiding moment is refused.
        CheckConstraint(
            "hidden_by_id IS NULL OR hidden_at IS NOT NULL", name="hidden_complete"
        ),
        Index(
            "uq_reputation_review_interaction_author",
            "interaction_id",
            "author_id",
            unique=True,
            postgresql_where=text("kind <> 'purchase'"),
        ),
        Index(
            "uq_reputation_review_purchase_pair",
            "listing_id",
            "author_id",
            "subject_id",
            unique=True,
            postgresql_where=text("kind = 'purchase'"),
        ),
        Index("ix_reputation_review_subject", "subject_id", "created_at", "id"),
        Index(
            "ix_reputation_review_pending",
            "interaction_id",
            postgresql_where=text("published_at IS NULL"),
        ),
    )

    listing_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing.id", ondelete="CASCADE")
    )
    interaction_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing_interaction.id", ondelete="CASCADE")
    )
    # The listing kind at the moment of the review: it selects the tag
    # catalogue and tells whether the pair is the interaction or a purchase.
    kind: Mapped[str] = mapped_column(String(32))
    author_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    author: Mapped[User] = relationship(
        lazy="joined", innerjoin=True, foreign_keys=[author_id]
    )
    subject_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    rating: Mapped[int]
    text: Mapped[str | None] = mapped_column(Text)
    # The end of the review window; the durable reveal deadline fires here.
    reveal_at: Mapped[datetime]
    # When the review became readable; empty until the reveal.
    published_at: Mapped[datetime | None]
    # Set by a moderator decision (#94) or a complaint hold (#91, without an
    # actor for the weighted hiding); the primary fields stay untouched.
    hidden_at: Mapped[datetime | None]
    moderation_decision_id: Mapped[UUID | None]
    hidden_by_id: Mapped[UUID | None] = mapped_column(ForeignKey("identity_user.id"))
    tags: Mapped[list[ReviewTag]] = relationship(
        lazy="selectin",
        cascade="all, delete-orphan",
        order_by="ReviewTag.tag",
    )
    reply: Mapped[ReviewReply | None] = relationship(
        lazy="joined", uselist=False, cascade="all, delete-orphan"
    )

    @property
    def author_name(self) -> str:
        return f"{self.author.first_name} {self.author.last_name}"


class ReviewReply(Entity):
    """The single public answer of the addressee to a review.

    ``review_id`` is unique, so a second answer is refused by the database
    as well as by the domain. The reply is public as soon as it is written;
    hiding the review hides its reply with it.
    """

    __tablename__ = "reputation_review_reply"
    __table_args__ = (
        CheckConstraint("char_length(text) > 0", name="text_not_empty"),
        UniqueConstraint("review_id"),
    )

    review_id: Mapped[UUID] = mapped_column(
        ForeignKey("reputation_review.id", ondelete="CASCADE")
    )
    author_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    author: Mapped[User] = relationship(lazy="joined", innerjoin=True)
    text: Mapped[str] = mapped_column(Text)

    @property
    def author_name(self) -> str:
        return f"{self.author.first_name} {self.author.last_name}"


class ReviewTag(Base):
    """One ready-made tag of the scenario attached to a review."""

    __tablename__ = "reputation_review_tag"

    review_id: Mapped[UUID] = mapped_column(
        ForeignKey("reputation_review.id", ondelete="CASCADE"), primary_key=True
    )
    tag: Mapped[str] = mapped_column(String(32), primary_key=True)


class ProfileAggregate(Entity):
    """Derived reputation and counters of one user (modules 2 and 5).

    One row per user, rebuilt from the primary data by the background job of
    :mod:`campus.modules.reputation.aggregates` or by the
    ``recompute-reputation`` command. The public rating is a projection of
    the stored sums instead of a column of its own: the service-wide mean
    ``m`` in the smoothed formula is the average over every stored eligible
    rating, so a review of one user changes only that user's row and the
    smoothing constant ``C`` stays a configuration value read at request
    time. Storing ``R`` itself would make every review of the service
    invalidate the ratings of every other profile.

    ``rating_sum`` also feeds ``m``: the sum over all rows is the sum of the
    ratings the service counts, and their number is ``rating_count``. A row
    is a cache of a deterministic projection, never a counter that grows: a
    repeated or parallel rebuild writes the same values.
    """

    __tablename__ = "reputation_profile_aggregate"
    __table_args__ = (
        CheckConstraint("rating_count >= 0", name="rating_count"),
        CheckConstraint("rating_sum >= 0", name="rating_sum"),
        CheckConstraint("rating_weight_sum >= 0", name="rating_weight_sum"),
        CheckConstraint("rating_weighted_sum >= 0", name="rating_weighted_sum"),
        CheckConstraint("completed_interactions >= 0", name="completed_interactions"),
        CheckConstraint("no_shows >= 0", name="no_shows"),
        CheckConstraint(
            "cancelled_after_acceptance >= 0", name="cancelled_after_acceptance"
        ),
        CheckConstraint("late_cancellations >= 0", name="late_cancellations"),
        CheckConstraint("jsonb_typeof(tag_counts) = 'object'", name="tag_counts"),
        UniqueConstraint("user_id"),
    )

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE")
    )
    # The eligible ratings: published, not hidden and within the pair limit.
    rating_count: Mapped[int] = mapped_column(default=0)
    # Their plain sum, the numerator of the service-wide mean ``m``.
    rating_sum: Mapped[int] = mapped_column(default=0)
    # The weighted sum of the formula and the sum of its weights.
    rating_weight_sum: Mapped[float] = mapped_column(Float, default=0.0)
    rating_weighted_sum: Mapped[float] = mapped_column(Float, default=0.0)
    completed_interactions: Mapped[int] = mapped_column(default=0)
    # Only counted no-shows: a disputed or removed mark is not final.
    no_shows: Mapped[int] = mapped_column(default=0)
    cancelled_after_acceptance: Mapped[int] = mapped_column(default=0)
    late_cancellations: Mapped[int] = mapped_column(default=0)
    # Tag code of a public review about the user to the number of its uses.
    tag_counts: Mapped[dict[str, int]] = mapped_column(
        JSONB, default=dict, server_default=text("'{}'::jsonb")
    )
    computed_at: Mapped[datetime]


class BadgeDefinition(Base):
    """The fixed bilingual badge catalog seeded by Alembic."""

    __tablename__ = "reputation_badge"

    code: Mapped[str] = mapped_column(String(32), primary_key=True)
    name_en: Mapped[str] = mapped_column(Text)
    name_ru: Mapped[str] = mapped_column(Text)
    description_en: Mapped[str] = mapped_column(Text)
    description_ru: Mapped[str] = mapped_column(Text)


class UserBadge(Base):
    __tablename__ = "reputation_user_badge"

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), primary_key=True
    )
    badge_code: Mapped[str] = mapped_column(
        ForeignKey("reputation_badge.code"), primary_key=True
    )
    awarded_at: Mapped[datetime]
