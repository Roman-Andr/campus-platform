"""No-show endpoints: personal marks, event votes and their results."""

from typing import Literal
from uuid import UUID

from fastapi import Request
from pydantic import BaseModel, ConfigDict, Field

from campus.core import clock
from campus.core.web import DbSession, Instant, Problem, ProblemError, api_router
from campus.core.web.problems import NOT_FOUND
from campus.modules.identity import ProfiledUser
from campus.modules.listings import Interaction, InteractionStatus, Listing
from campus.modules.moderation import DisputeAttachmentsInput, DisputeStatus
from campus.modules.reputation.models import NoShowKind, NoShowMark, NoShowStatus
from campus.modules.reputation.no_show import (
    NO_SHOW_FORBIDDEN,
    EventNoShowState,
    NoShowState,
    dispute_event_no_show,
    mark_loan_not_returned,
    mark_no_show,
    no_show_state,
    vote_event_not_held,
)
from campus.modules.reputation.no_show import (
    event_result as read_event_result,
)

no_show_router = api_router(
    prefix="/listings/{listing_id}/interactions/{interaction_id}/no-show",
    tags=["No-shows"],
    responses={
        401: {"model": Problem},
        403: {"model": Problem},
        404: {"model": Problem},
        409: {"model": Problem},
        422: {"model": Problem},
    },
)
event_no_show_router = api_router(
    prefix="/listings/{listing_id}/event/no-show",
    tags=["Event no-shows"],
    responses={
        401: {"model": Problem},
        403: {"model": Problem},
        404: {"model": Problem},
        409: {"model": Problem},
        422: {"model": Problem},
    },
)
loan_router = api_router(
    prefix="/listings/{listing_id}/interactions/{interaction_id}/not-returned",
    tags=["Loans"],
    responses={
        401: {"model": Problem},
        403: {"model": Problem},
        404: {"model": Problem},
        409: {"model": Problem},
        422: {"model": Problem},
    },
)


class NoShowReasonInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    reason: str = Field(
        min_length=1,
        description=(
            "Why the meeting did not take place. The configured limit is"
            " applied by the domain and reported as a problem."
        ),
    )


class NoShowMarkOutput(BaseModel):
    id: UUID
    kind: NoShowKind
    status: NoShowStatus
    reporter_id: UUID | None = Field(
        description="Who marked the no-show; null for an automatic rule."
    )
    subject_id: UUID = Field(description="The participant the no-show is charged to.")
    reason: str | None
    created_at: Instant
    disputed_at: Instant | None
    removed_at: Instant | None


class NoShowDisputeOutput(BaseModel):
    id: UUID
    status: DisputeStatus
    opened_at: Instant
    resolved_at: Instant | None
    resolution: str | None


class NoShowOutput(BaseModel):
    listing_id: UUID
    interaction_id: UUID
    status: InteractionStatus
    basis: Literal["unmarked", "marked", "automatic", "mutual_dispute", "completed"] = (
        Field(
            description=(
                "How the current state was reached: no mark yet, a participant's"
                " allegation, the automatic 7-day rule, mutual allegations under"
                " dispute, or a confirmed completion."
            )
        )
    )
    marks: list[NoShowMarkOutput]
    dispute: NoShowDisputeOutput | None
    no_show_at: Instant | None = Field(
        description="When the interaction became 'did not take place'."
    )
    mark_from: Instant | None = Field(
        description="The first moment a no-show may be marked."
    )
    auto_after: Instant | None = Field(
        description=(
            "When an unmarked interaction becomes 'did not take place'"
            " without a no-show."
        )
    )
    can_mark: bool = Field(
        description="Whether the requesting participant may mark a no-show now."
    )
    server_time: Instant


class EventNoShowVoteInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    reason: str | None = Field(
        default=None, description="An optional explanation visible only to the voter."
    )


class EventNoShowOutput(BaseModel):
    listing_id: UUID
    organizer_id: UUID
    registered: int = Field(ge=0)
    votes: int = Field(ge=0)
    threshold: int = Field(ge=0, description="ceil(registered / 3).")
    not_held: bool = Field(description="Whether the organiser is already charged.")
    organizer_mark: NoShowMarkOutput | None
    dispute: NoShowDisputeOutput | None
    dispute_deadline: Instant | None
    participant_marks: list[NoShowMarkOutput]
    vote_opens_at: Instant | None
    vote_closes_at: Instant | None
    can_vote: bool
    can_dispute: bool = Field(
        description=("Whether the requester may dispute the organiser's no-show now.")
    )
    voted: bool = Field(description="Whether the requester has already voted.")
    own_vote_reason: str | None = Field(
        default=None, description="Only the requesting voter's explanation."
    )
    vote_reason_max_length: int = Field(description="Maximum reason length.")
    server_time: Instant


def mark_output(mark: NoShowMark) -> NoShowMarkOutput:
    return NoShowMarkOutput(
        id=mark.id,
        kind=NoShowKind(mark.kind),
        status=NoShowStatus(mark.status),
        reporter_id=mark.reporter_id,
        subject_id=mark.subject_id,
        reason=mark.reason,
        created_at=mark.created_at,
        disputed_at=mark.disputed_at,
        removed_at=mark.removed_at,
    )


def no_show_output(state: NoShowState) -> NoShowOutput:
    dispute = state.dispute
    return NoShowOutput(
        listing_id=state.listing_id,
        interaction_id=state.interaction_id,
        status=state.status,
        basis=state.basis,
        marks=[mark_output(mark) for mark in state.marks],
        dispute=None
        if dispute is None
        else NoShowDisputeOutput(
            id=dispute.id,
            status=DisputeStatus(dispute.status),
            opened_at=dispute.opened_at,
            resolved_at=dispute.resolved_at,
            resolution=dispute.resolution,
        ),
        no_show_at=state.no_show_at,
        mark_from=state.mark_from,
        auto_after=state.auto_after,
        can_mark=state.can_mark,
        server_time=clock.now(),
    )


def event_output(
    state: EventNoShowState, viewer_id: UUID, reason_max_length: int
) -> EventNoShowOutput:
    organizer_mark = state.organizer_mark
    can_dispute = (
        viewer_id == state.organizer_id
        and state.dispute is None
        and organizer_mark is not None
        and organizer_mark.kind == NoShowKind.EVENT_VOTE.value
        and organizer_mark.status == NoShowStatus.COUNTED.value
        and state.dispute_deadline is not None
        and clock.now() <= state.dispute_deadline
    )
    return EventNoShowOutput(
        listing_id=state.listing_id,
        organizer_id=state.organizer_id,
        registered=state.registered,
        votes=state.votes,
        threshold=state.threshold,
        not_held=state.not_held,
        organizer_mark=None if organizer_mark is None else mark_output(organizer_mark),
        dispute=None
        if state.dispute is None
        else NoShowDisputeOutput(
            id=state.dispute.id,
            status=DisputeStatus(state.dispute.status),
            opened_at=state.dispute.opened_at,
            resolved_at=state.dispute.resolved_at,
            resolution=state.dispute.resolution,
        ),
        dispute_deadline=state.dispute_deadline,
        participant_marks=[mark_output(mark) for mark in state.participant_marks],
        vote_opens_at=state.vote_opens_at,
        vote_closes_at=state.vote_closes_at,
        can_vote=state.can_vote and viewer_id in state.registered_ids,
        can_dispute=can_dispute,
        voted=viewer_id in state.votes_by_voter,
        own_vote_reason=state.votes_by_voter.get(viewer_id),
        vote_reason_max_length=reason_max_length,
        server_time=clock.now(),
    )


async def no_show_context(
    session: DbSession,
    listing_id: UUID,
    interaction_id: UUID,
    actor_id: UUID,
) -> tuple[Listing, Interaction]:
    """Load the interaction and refuse everybody but its two participants."""
    listing = await session.get(Listing, listing_id)
    if listing is None:
        raise ProblemError(NOT_FOUND)
    interaction = await session.get(Interaction, interaction_id)
    if interaction is None or interaction.listing_id != listing.id:
        raise ProblemError(NOT_FOUND)
    if actor_id not in (listing.author_id, interaction.participant_id):
        raise ProblemError(NO_SHOW_FORBIDDEN)
    return listing, interaction


@no_show_router.post("")
async def mark_interaction_no_show(  # noqa: PLR0913, PLR0917 - request context
    listing_id: UUID,
    interaction_id: UUID,
    data: NoShowReasonInput,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> NoShowOutput:
    """Mark that the meeting did not take place, or answer a mutual allegation.

    A participant may mark the other one no earlier than 24 hours after the
    agreed meeting and no later than 7 days, always with a reason. If both
    participants mark each other, one dispute is opened and neither no-show
    counts until the moderator decides. A repeat by the same participant is a
    no-op. A handed-over loan is refused: its item is an obligation, and the
    loan ends with the return or with the owner's "not returned" mark.
    """
    state = await mark_no_show(
        session,
        listing_id,
        interaction_id,
        principal.user_id,
        data.reason,
        request.app.state.settings,
    )
    return no_show_output(state)


@no_show_router.get("")
async def interaction_no_show(
    listing_id: UUID,
    interaction_id: UUID,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> NoShowOutput:
    """The current result of the interaction and the basis of every mark."""
    listing, interaction = await no_show_context(
        session, listing_id, interaction_id, principal.user_id
    )
    state = await no_show_state(
        session,
        listing,
        interaction,
        principal.user_id,
        request.app.state.settings,
    )
    return no_show_output(state)


@event_no_show_router.post("/votes")
async def vote_event(
    listing_id: UUID,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
    data: EventNoShowVoteInput | None = None,
) -> EventNoShowOutput:
    """Vote that an event did not take place.

    A registered participant may vote during the 7 days after the event.
    Repeating the vote changes nothing. At a third of the registrations,
    rounded up, the organiser receives a no-show and the automatic
    participant no-shows are lifted; the organiser can dispute it (#94).
    """
    state = await vote_event_not_held(
        session,
        listing_id,
        principal.user_id,
        request.app.state.settings,
        reason=data.reason if data is not None else None,
    )
    return event_output(
        state, principal.user_id, request.app.state.settings.no_show_reason_max_length
    )


class EventDisputeOpenInput(DisputeAttachmentsInput):
    """Optional details of the organiser's event dispute."""

    reason: str | None = Field(
        default=None,
        min_length=1,
        description="The organiser's account, recorded in the case and its chronology.",
    )


@event_no_show_router.post("/dispute", responses={503: {"model": Problem}})
async def dispute_event_no_show_endpoint(
    listing_id: UUID,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
    data: EventDisputeOpenInput | None = None,
) -> EventNoShowOutput:
    """Dispute the organiser's no-show charged by the event vote.

    Only the organiser may do this, within 7 days after the charge. The
    no-show stops counting until the moderator decides (#94); repeating the
    request returns the same open case. An omitted body is accepted.
    """
    data = data or EventDisputeOpenInput()
    state = await dispute_event_no_show(
        session,
        listing_id,
        principal.user_id,
        request.app.state.settings,
        reason=data.reason,
        attachment_ids=data.attachment_file_ids,
    )
    return event_output(
        state, principal.user_id, request.app.state.settings.no_show_reason_max_length
    )


@event_no_show_router.get("")
async def event_no_show(
    listing_id: UUID,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> EventNoShowOutput:
    """Votes, the threshold and the marks of an event."""
    state = await read_event_result(
        session,
        listing_id,
        principal.user_id,
        request.app.state.settings,
    )
    return event_output(
        state, principal.user_id, request.app.state.settings.no_show_reason_max_length
    )


@loan_router.post("")
async def mark_not_returned(
    listing_id: UUID,
    interaction_id: UUID,
    request: Request,
    session: DbSession,
    principal: ProfiledUser,
) -> NoShowOutput:
    """The owner marks a lent item as not returned after the configured wait.

    The interaction moves to "did not take place" and the borrower gets the
    no-show of #66. The owner may use it only after the return deadline plus
    the configured wait (appendix 4: 3 days); earlier requests are refused
    with the earliest allowed moment. The borrower may answer within the
    dispute window, which suspends the marks until the moderator decides
    (#94). The item is not back, so the listing keeps its occupied place and
    the return deadline stays visible.
    """
    state = await mark_loan_not_returned(
        session,
        listing_id,
        interaction_id,
        principal.user_id,
        request.app.state.settings,
    )
    return no_show_output(state)
