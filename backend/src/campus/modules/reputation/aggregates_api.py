"""Read endpoint of the derived profile rating and counters."""

from typing import Literal
from uuid import UUID

from fastapi import Request
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Settings
from campus.core.web import CurrentUser, DbSession, Problem, api_router
from campus.modules.identity import INACTIVE_ACCOUNT_TYPES, User
from campus.modules.reputation.aggregates import (
    ProfileReputation,
    profile_reputation,
)

reputation_router = api_router(
    prefix="/users/{user_id}/reputation",
    tags=["Reputation"],
    responses={
        401: {"model": Problem},
        404: {"model": Problem},
        422: {"model": Problem},
    },
)


LIMITED = (
    " Null for a graduate or a former employee: their profile shows only the rating."
)


class TagCountOutput(BaseModel):
    """How many public reviews about the profile carry one ready-made tag."""

    tag: str = Field(description="Stable tag code of the review scenario.")
    count: int = Field(ge=0)


class ProfileReputationOutput(BaseModel):
    """The aggregates a profile page may show; never a contact address."""

    user_id: UUID
    rating: float | None = Field(
        description=(
            "Smoothed rating R = (C*m + sum(w*r)) / (C + sum(w)); null when"
            " fewer than 4 eligible ratings exist or no average can be formed."
        )
    )
    rating_state: Literal["rated", "few_reviews"] = Field(
        description=(
            "``few_reviews`` while the profile has up to 3 eligible ratings:"
            " the client shows the label instead of a number."
        )
    )
    rating_count: int = Field(
        ge=0,
        description=(
            "Eligible ratings: published, not hidden by moderation and within"
            " the pair limit of the UTC calendar month."
        ),
    )
    completed_interactions: int | None = Field(
        ge=0,
        description="Completed interactions of either side of the profile." + LIMITED,
    )
    no_shows: int | None = Field(
        ge=0,
        description=(
            "Counted no-shows only: a disputed or removed mark is not final"
            " and is not included." + LIMITED
        ),
    )
    cancelled_after_acceptance: int | None = Field(
        ge=0,
        description="Cancellations the user made after the acceptance." + LIMITED,
    )
    late_cancellations: int | None = Field(
        ge=0, description="Late cancellations charged to the user." + LIMITED
    )
    tags: list[TagCountOutput] | None = Field(
        description=(
            "Tag counters of the public reviews about the user, most used first."
            + LIMITED
        )
    )


def output(
    value: ProfileReputation, *, limited: bool = False
) -> ProfileReputationOutput:
    """The output of ``value``; a ``limited`` profile keeps only the rating."""
    ordered = sorted(value.tag_counts.items(), key=lambda item: (-item[1], item[0]))
    if limited:
        return ProfileReputationOutput(
            user_id=value.user_id,
            rating=value.rating,
            rating_state=value.rating_state,
            rating_count=value.rating_count,
            completed_interactions=None,
            no_shows=None,
            cancelled_after_acceptance=None,
            late_cancellations=None,
            tags=None,
        )
    return ProfileReputationOutput(
        user_id=value.user_id,
        rating=value.rating,
        rating_state=value.rating_state,
        rating_count=value.rating_count,
        completed_interactions=value.completed_interactions,
        no_shows=value.no_shows,
        cancelled_after_acceptance=value.cancelled_after_acceptance,
        late_cancellations=value.late_cancellations,
        tags=[TagCountOutput(tag=tag, count=count) for tag, count in ordered],
    )


async def public_reputation(
    session: AsyncSession, user_id: UUID, settings: Settings
) -> ProfileReputationOutput:
    """The aggregates a profile page may show, by the subject's account type.

    A graduate or a former employee shows only the rating (specification,
    5.1.1, module 2, item 4): the counters and the tags are left out for
    every reader. An unknown user answers 404.
    """
    value = await profile_reputation(session, user_id, settings)
    account_type = await session.scalar(
        select(User.account_type).where(User.id == user_id)
    )
    return output(value, limited=account_type in INACTIVE_ACCOUNT_TYPES)


@reputation_router.get("")
async def read_profile_reputation(
    user_id: UUID,
    request: Request,
    session: DbSession,
    principal: CurrentUser,  # noqa: ARG001 - the sign-in check is the dependency
) -> ProfileReputationOutput:
    """The public aggregates of a profile: any signed-in user sees the same.

    The response carries no contact data, and the counters never include a
    review that is not published or is hidden by moderation, so the rating
    and the tags cannot reveal such a review. A profile without enough
    eligible ratings reports ``few_reviews`` and no number. A graduate or a
    former employee shows only the rating: the counters and tags are null.
    """
    return await public_reputation(session, user_id, request.app.state.settings)
