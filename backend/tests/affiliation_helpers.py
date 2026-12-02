"""Seed proof using the domain entry point shared with the future channels."""

from uuid import UUID

from campus.modules.identity.affiliations import (
    AreaKind,
    ConfirmationChannel,
    confirm_affiliation,
    user_affiliations,
)
from tests.test_profile import Account


def account_id(account: Account) -> UUID:
    return UUID(account.tokens["user"]["id"])


async def confirm_areas(account: Account, *kinds: AreaKind) -> None:
    user_id = account_id(account)
    async with account.auth.app.state.session_factory() as session, session.begin():
        for claim in await user_affiliations(session, user_id):
            if not kinds or AreaKind(claim.kind) in kinds:
                await confirm_affiliation(
                    session,
                    user_id=user_id,
                    claim_id=claim.id,
                    channel=ConfirmationChannel.LIST,
                    actor_id=None,
                    settings=account.auth.settings,
                )
