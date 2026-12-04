"""Complaint reasons, complaints with their cases, and dispute cases.

Reasons are never hard-deleted: complaints reference them and keep their own
immutable snapshot of the basis (#91), while the catalogue row keeps the
published rules version and clause it was bound to. A deactivated reason is
hidden from the complaint form but stays readable for the panel and history.

A dispute is one case about one interaction or one event. #66 opens the case
of mutual no-show allegations; the moderator decision and the other dispute
grounds belong to #94.
"""

from datetime import datetime
from decimal import Decimal
from enum import StrEnum
from uuid import UUID

from sqlalchemy import (
    CheckConstraint,
    ForeignKey,
    Index,
    Numeric,
    String,
    Text,
    UniqueConstraint,
    Uuid,
    text,
)
from sqlalchemy.dialects.postgresql import ARRAY
from sqlalchemy.orm import Mapped, mapped_column, relationship

from campus.core import clock
from campus.core.db import Base, Entity, LocalizedName
from campus.modules.identity import DocumentVersion
from campus.modules.listings import Interaction, Listing

CODE_MAX_LENGTH = 64
CLAUSE_MAX_LENGTH = 200
CODE_PATTERN = r"^[a-z][a-z0-9_]*$"


class ComplaintReason(LocalizedName, Entity):
    """A selectable complaint reason and the rules clause it stands for."""

    __tablename__ = "moderation_complaint_reason"
    __table_args__ = (
        UniqueConstraint("code"),
        CheckConstraint(f"code ~ '{CODE_PATTERN}'", name="code_format"),
        CheckConstraint(
            "length(name_ru) > 0 AND length(name_en) > 0", name="names_nonempty"
        ),
        CheckConstraint(
            f"char_length(rules_clause) BETWEEN 1 AND {CLAUSE_MAX_LENGTH}",
            name="clause_length",
        ),
        CheckConstraint("version > 0", name="version_positive"),
    )

    code: Mapped[str] = mapped_column(String(CODE_MAX_LENGTH))
    rules_document_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_document_version.id", ondelete="RESTRICT"), index=True
    )
    rules_clause: Mapped[str] = mapped_column(String(CLAUSE_MAX_LENGTH))
    active: Mapped[bool] = mapped_column(default=True)
    # Optimistic concurrency of the panel; a stale edit is rejected.
    version: Mapped[int] = mapped_column(default=1)

    rules_document: Mapped[DocumentVersion] = relationship(lazy="raise")

    @property
    def rules_version(self) -> int:
        """Version number of the rules document the reason is bound to."""
        return self.rules_document.version


class DisputeKind(StrEnum):
    """The disputed subject of a case.

    ``not_returned`` is the borrower disputing the owner's "not returned"
    mark of a loan; ``payment`` is an unconfirmed payment mark of a group
    purchase share (#54, #94).
    """

    NO_SHOW = "no_show"
    NOT_RETURNED = "not_returned"
    PAYMENT = "payment"
    POINTS = "points"


class DisputeStatus(StrEnum):
    """Open cases wait for a moderator decision (#94)."""

    OPEN = "open"
    RESOLVED = "resolved"


class DisputeAction(StrEnum):
    """The outcome of a moderator decision.

    ``keep`` leaves the disputed facts in force; ``lift_no_show`` removes
    the no-show marks while the interaction stays "did not take place";
    ``complete`` closes the interaction as completed; the payment actions
    answer the suspended payment mark. ``late_qr`` and ``legacy`` are
    system resolutions: a QR code formed before the mark, and a case
    created before #94 existed.
    """

    KEEP = "keep"
    LIFT_NO_SHOW = "lift_no_show"
    COMPLETE = "complete"
    CONFIRM_PAYMENT = "confirm_payment"
    REJECT_PAYMENT = "reject_payment"
    REDUCE_POINTS = "reduce_points"
    CANCEL_POINTS = "cancel_points"
    LATE_QR = "late_qr"
    LEGACY = "legacy"


DISPUTE_ACTIONS_BY_KIND: dict[str, frozenset[DisputeAction]] = {
    DisputeKind.NO_SHOW.value: frozenset(
        {DisputeAction.KEEP, DisputeAction.LIFT_NO_SHOW, DisputeAction.COMPLETE}
    ),
    DisputeKind.NOT_RETURNED.value: frozenset(
        {DisputeAction.KEEP, DisputeAction.LIFT_NO_SHOW, DisputeAction.COMPLETE}
    ),
    DisputeKind.PAYMENT.value: frozenset(
        {DisputeAction.CONFIRM_PAYMENT, DisputeAction.REJECT_PAYMENT}
    ),
    DisputeKind.POINTS.value: frozenset(
        {DisputeAction.KEEP, DisputeAction.REDUCE_POINTS, DisputeAction.CANCEL_POINTS}
    ),
}


class Dispute(Entity):
    """One case about one interaction or one event.

    #66 opens the case automatically when both participants accuse each
    other of a no-show; the other participants open a case about a mark
    against them, and a purchase participant opens one about an unanswered
    payment mark (#94). The unique interaction keeps a pair of mutual
    allegations from opening two cases. A case about an event vote has no
    interaction. ``event_at`` is the moment of the disputed event the
    seven-day opening window is counted from, not the start of the
    interaction. ``version`` is the optimistic lock of the single decision:
    two moderators cannot overwrite each other.
    """

    __tablename__ = "moderation_dispute"
    __table_args__ = (
        CheckConstraint(
            "kind IN ('no_show','not_returned','payment','points')", name="kind"
        ),
        CheckConstraint(
            "kind <> 'points' OR interaction_id IS NOT NULL", name="points_subject"
        ),
        CheckConstraint("status IN ('open','resolved')", name="status"),
        CheckConstraint(
            "action IS NULL OR action IN ("
            "'keep','lift_no_show','complete','confirm_payment',"
            "'reject_payment','reduce_points','cancel_points','late_qr','legacy')",
            name="action",
        ),
        CheckConstraint("version > 0", name="version_positive"),
        CheckConstraint(
            "(status = 'resolved') = (resolved_at IS NOT NULL)", name="resolution_time"
        ),
        CheckConstraint(
            "(resolved_at IS NULL) = (resolution IS NULL)", name="resolution_reason"
        ),
        CheckConstraint(
            "(status = 'resolved') = (action IS NOT NULL)", name="resolution_action"
        ),
        CheckConstraint(
            "(kind = 'payment') = (payment_claim_id IS NOT NULL)",
            name="payment_subject",
        ),
        CheckConstraint(
            "statement IS NULL OR char_length(statement) > 0",
            name="statement_not_empty",
        ),
        CheckConstraint("event_at <= opened_at", name="event_before_opening"),
        UniqueConstraint("payment_claim_id"),
        Index(
            "uq_moderation_dispute_interaction_subject",
            "interaction_id",
            unique=True,
            postgresql_where=text("kind IN ('no_show','not_returned')"),
        ),
        Index(
            "uq_moderation_dispute_points_subject",
            "interaction_id",
            unique=True,
            postgresql_where=text("kind = 'points'"),
        ),
        Index(
            "uq_moderation_dispute_event",
            "listing_id",
            unique=True,
            postgresql_where=text("interaction_id IS NULL"),
        ),
        Index("ix_moderation_dispute_status", "status", "opened_at"),
        Index("ix_moderation_dispute_kind", "kind", "opened_at"),
    )

    kind: Mapped[str] = mapped_column(String(16), default=DisputeKind.NO_SHOW)
    status: Mapped[str] = mapped_column(String(16), default=DisputeStatus.OPEN)
    listing_id: Mapped[UUID] = mapped_column(
        ForeignKey("listing.id", ondelete="CASCADE")
    )
    interaction_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("listing_interaction.id", ondelete="CASCADE")
    )
    payment_claim_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("listing_payment_claim.id", ondelete="RESTRICT")
    )
    # The participant who opened the case; empty for a case opened before #94.
    opened_by_id: Mapped[UUID | None] = mapped_column(ForeignKey("identity_user.id"))
    # The moment of the disputed event, from which the opening window runs.
    event_at: Mapped[datetime]
    opened_at: Mapped[datetime] = mapped_column(default=clock.now)
    # The opener's account of the case; the mark itself keeps its reason.
    statement: Mapped[str | None] = mapped_column(Text)
    resolved_at: Mapped[datetime | None] = mapped_column(index=True)
    # The decision in force and the moderator's justification.
    action: Mapped[str | None] = mapped_column(String(32))
    resolution: Mapped[str | None] = mapped_column(Text)
    resolved_by_id: Mapped[UUID | None] = mapped_column(ForeignKey("identity_user.id"))
    # Optimistic concurrency of the moderator panel (#94).
    version: Mapped[int] = mapped_column(default=1)

    listing: Mapped[Listing] = relationship(lazy="raise", viewonly=True)
    interaction: Mapped[Interaction | None] = relationship(lazy="raise", viewonly=True)

    @property
    def author_id(self) -> UUID:
        """The author of the listing, for the queue without a second query."""
        return self.listing.author_id

    @property
    def participant_id(self) -> UUID | None:
        """The other participant of an interaction case, if any."""
        return None if self.interaction is None else self.interaction.participant_id


class ComplaintTargetType(StrEnum):
    """What a complaint is about; the typed extension point of #91.

    ``listing`` covers every kind of the shared feed aggregate, including
    informational publications. Forum topics, page posts, polls and
    comments of modules 16 and 20 are added here together with a check
    constraint migration and a :class:`ComplaintTarget` adapter.
    """

    LISTING = "listing"
    MESSAGE = "message"
    REVIEW = "review"
    PROFILE = "profile"
    PUBLICATION = "publication"
    COMMENT = "comment"


class ComplaintCaseStatus(StrEnum):
    OPEN = "open"
    UPHELD = "upheld"
    DISMISSED = "dismissed"


class ComplaintStatus(StrEnum):
    """A complaint is open until its case is decided."""

    OPEN = "open"
    CONFIRMED = "confirmed"
    REJECTED = "rejected"


class HideSource(StrEnum):
    """Why the content of a case was hidden until the decision."""

    WEIGHT = "weight"
    HEADMAN = "headman"


TARGET_TYPES_SQL = "'listing','message','review','profile','publication','comment'"
WEIGHT_SCALE = 4


class ComplaintCase(Entity):
    """The moderation case of one object: every open complaint about it.

    One open case per object, kept by a partial unique index; a decided
    case is history, and a later complaint opens a new one. ``weight`` is
    the sum of the open complaint weights; ``hidden_at`` and ``hide_source``
    record that this case hid the content until the decision, and
    ``prioritized_at`` puts the case at the head of the moderator queue.
    ``version`` is the optimistic lock of the single decision.
    """

    __tablename__ = "moderation_complaint_case"
    __table_args__ = (
        CheckConstraint(f"target_type IN ({TARGET_TYPES_SQL})", name="target_type"),
        CheckConstraint("status IN ('open','upheld','dismissed')", name="status"),
        CheckConstraint("weight >= 0", name="weight_non_negative"),
        CheckConstraint("version > 0", name="version_positive"),
        CheckConstraint(
            "hide_source IS NULL OR hide_source IN ('weight','headman')",
            name="hide_source",
        ),
        CheckConstraint(
            "(hidden_at IS NULL) = (hide_source IS NULL)", name="hidden_source"
        ),
        CheckConstraint(
            "priority = (prioritized_at IS NOT NULL)", name="priority_time"
        ),
        CheckConstraint("hidden_at IS NULL OR priority", name="hidden_priority"),
        CheckConstraint(
            "(status = 'open') = (decided_at IS NULL)", name="decision_time"
        ),
        CheckConstraint(
            "(decided_at IS NULL) = (decided_by_id IS NULL)", name="decision_actor"
        ),
        CheckConstraint(
            "(decided_at IS NULL) = (decision_reason IS NULL)", name="decision_reason"
        ),
        Index(
            "uq_moderation_complaint_case_open_target",
            "target_type",
            "target_id",
            unique=True,
            postgresql_where=text("status = 'open'"),
        ),
        Index("ix_moderation_complaint_case_target", "target_type", "target_id"),
        Index(
            "ix_moderation_complaint_case_queue",
            "status",
            "priority",
            "opened_at",
        ),
        Index("ix_moderation_complaint_case_author", "author_id", "status"),
    )

    target_type: Mapped[str] = mapped_column(String(16))
    # No foreign key: the targets live in different tables and modules.
    target_id: Mapped[UUID]
    # The author of the content, resolved on the server when the case opened.
    author_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    status: Mapped[str] = mapped_column(String(16), default=ComplaintCaseStatus.OPEN)
    weight: Mapped[Decimal] = mapped_column(
        Numeric(8, WEIGHT_SCALE), default=Decimal(0)
    )
    opened_at: Mapped[datetime] = mapped_column(default=clock.now)
    hidden_at: Mapped[datetime | None]
    auto_hidden_at: Mapped[datetime | None]
    hide_source: Mapped[str | None] = mapped_column(String(16))
    hidden_by_id: Mapped[UUID | None] = mapped_column(ForeignKey("identity_user.id"))
    # The head of the queue: hidden content and threshold or headman cases.
    priority: Mapped[bool] = mapped_column(default=False)
    prioritized_at: Mapped[datetime | None]
    decided_at: Mapped[datetime | None] = mapped_column(index=True)
    decided_by_id: Mapped[UUID | None] = mapped_column(ForeignKey("identity_user.id"))
    decision_reason: Mapped[str | None] = mapped_column(Text)
    version: Mapped[int] = mapped_column(default=1)


class Complaint(Entity):
    """One complaint of one person in one case.

    The reason is copied when the complaint is filed: a later edit of the
    catalogue or the rules does not change the basis of an old complaint.
    ``weight`` is the complainant's weight at that moment. The unique pair
    of case and complainant is the repeat policy: a repeated complaint
    about an object whose case is still open returns the first one and
    adds no weight; after the decision a new complaint opens a new case.
    """

    __tablename__ = "moderation_complaint"
    __table_args__ = (
        UniqueConstraint("case_id", "reporter_id"),
        CheckConstraint("status IN ('open','confirmed','rejected')", name="status"),
        CheckConstraint("weight >= 0", name="weight_non_negative"),
        CheckConstraint(
            "comment IS NULL OR char_length(comment) > 0", name="comment_not_empty"
        ),
        Index("ix_moderation_complaint_reporter", "reporter_id", "created_at"),
    )

    case_id: Mapped[UUID] = mapped_column(
        ForeignKey("moderation_complaint_case.id", ondelete="RESTRICT"), index=True
    )
    reporter_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    reason_id: Mapped[UUID] = mapped_column(
        ForeignKey("moderation_complaint_reason.id", ondelete="RESTRICT")
    )
    reason_code: Mapped[str] = mapped_column(String(CODE_MAX_LENGTH))
    reason_name_ru: Mapped[str] = mapped_column(Text)
    reason_name_en: Mapped[str] = mapped_column(Text)
    rules_document_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_document_version.id", ondelete="RESTRICT")
    )
    rules_clause: Mapped[str] = mapped_column(String(CLAUSE_MAX_LENGTH))
    comment: Mapped[str | None] = mapped_column(Text)
    weight: Mapped[Decimal] = mapped_column(Numeric(8, WEIGHT_SCALE))
    status: Mapped[str] = mapped_column(String(16), default=ComplaintStatus.OPEN)
    # Ids of the chat messages copied into immutable snapshots of the chat
    # module; empty for every other target.
    message_ids: Mapped[list[UUID]] = mapped_column(
        ARRAY(Uuid), default=list, server_default=text("'{}'")
    )
    reviewed_at: Mapped[datetime | None]

    case: Mapped[ComplaintCase] = relationship(lazy="raise")

    @property
    def target_type(self) -> str:
        return self.case.target_type

    @property
    def target_id(self) -> UUID:
        return self.case.target_id

    def reason_name_in(self, locale: str) -> str:
        return self.reason_name_en if locale == "en" else self.reason_name_ru


class ReporterStanding(Base):
    """A complainant's reviewed complaints, the input of their weight.

    ``reviewed`` and ``confirmed`` are the ``n`` and ``a`` of the weight
    formula; ``false_streak`` counts rejected complaints in a row and is
    reset by a confirmed one. A missing row means nothing was reviewed.
    """

    __tablename__ = "moderation_reporter_standing"
    __table_args__ = (
        CheckConstraint(
            "reviewed >= 0 AND confirmed >= 0 AND confirmed <= reviewed",
            name="counts",
        ),
        CheckConstraint("false_streak >= 0", name="false_streak"),
    )

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), primary_key=True
    )
    reviewed: Mapped[int] = mapped_column(default=0)
    confirmed: Mapped[int] = mapped_column(default=0)
    false_streak: Mapped[int] = mapped_column(default=0)
    updated_at: Mapped[datetime] = mapped_column(default=clock.now)


class SanctionObligation(Entity):
    """An obligation excluded from automatic cancellation for manual review."""

    __tablename__ = "moderation_sanction_obligation"
    __table_args__ = (
        CheckConstraint("kind IN ('paid_purchase','issued_loan')", name="kind"),
    )

    decision_id: Mapped[UUID] = mapped_column(index=True)
    listing_id: Mapped[UUID]
    interaction_id: Mapped[UUID | None]
    kind: Mapped[str] = mapped_column(String(16))
