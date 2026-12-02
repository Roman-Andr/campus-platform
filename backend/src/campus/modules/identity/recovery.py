"""Replace a verified sign-in address after an in-person identity check."""

from sqlalchemy import delete, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Locale, Settings
from campus.core.web import ProblemError
from campus.modules.identity.api import EMAIL_CONFLICT
from campus.modules.identity.emails import (
    EMAIL_KIND_INVALID,
    EMAIL_NOT_FOUND,
    AddressInput,
    check_address,
    notify_account_security,
    recalculate_account,
)
from campus.modules.identity.models import SignInCode, User, UserEmail
from campus.modules.identity.official_lists import confirm_from_address
from campus.modules.university import AccountType


async def recover_login_email(  # noqa: PLR0913 - recovery evidence and context
    session: AsyncSession,
    user: User,
    *,
    new_email: str,
    replaced_email: str,
    locale: Locale,
    settings: Settings,
) -> None:
    """Change an account's addresses with the account row lock held."""
    addresses = {
        row.email: row
        for row in await session.scalars(
            select(UserEmail).where(UserEmail.user_id == user.id)
        )
    }
    replaced = addresses.get(replaced_email)
    if replaced is None:
        raise ProblemError(EMAIL_NOT_FOUND)
    if new_email == replaced_email:
        raise ProblemError(EMAIL_CONFLICT)
    active = user.account_type in (AccountType.STUDENT, AccountType.EMPLOYEE)
    new = AddressInput(email=new_email, kind="corporate" if active else "backup")
    await check_address(session, new, owner_id=user.id)
    existing = addresses.get(new.email)
    if existing is not None and existing.kind != new.kind:
        raise ProblemError(EMAIL_KIND_INVALID)

    # Notify every address held before recovery, including ones being detached.
    await notify_account_security(session, user.id, locale=locale)
    await session.execute(
        delete(SignInCode).where(
            (SignInCode.user_id == user.id)
            | (
                SignInCode.user_id.is_(None)
                & SignInCode.email.in_((new.email, replaced_email))
            )
        )
    )
    for address in tuple(addresses.values()):
        if address is replaced or (
            new.kind == "backup"
            and address.kind == "backup"
            and address is not existing
        ):
            await session.delete(address)
            del addresses[address.email]
    await session.flush()

    try:
        async with session.begin_nested():
            if existing is None:
                session.add(
                    UserEmail(
                        user_id=user.id,
                        email=new.email,
                        kind=new.kind,
                        verified_at=clock.now(),
                    )
                )
            if user.email not in addresses:
                user.email = new.email
            await session.flush()
    except IntegrityError:
        raise ProblemError(EMAIL_CONFLICT) from None
    if active:
        await recalculate_account(session, user)
        await confirm_from_address(session, user, new.email, settings)
