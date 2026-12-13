"""Fresh authorization around private object I/O with no held database lease."""

from fastapi import Request
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.web import ProblemError
from campus.core.web.auth import (
    MEMBER_ACTION,
    MEMBER_READ_OPERATION,
    UNAUTHORIZED,
    Principal,
    authenticate,
)
from campus.core.web.problems import NOT_FOUND
from campus.core.web.routing import check_account_gates


async def release_read_preflight(request: Request, session: AsyncSession) -> None:
    # These routes are not delegated operations. Refuse rather than touching
    # an enclosing member transaction if that is changed in the future.
    if MEMBER_ACTION in request.scope or MEMBER_READ_OPERATION in request.scope:
        raise ProblemError(NOT_FOUND)
    # ApiRoute has performed the account and consent SELECTs/advisory
    # locks; the handler has read only. End that transaction so neither
    # a slow client nor private object storage holds a database lease.
    await session.rollback()


async def reauthorize(
    request: Request, session: AsyncSession, principal: Principal
) -> None:
    if await authenticate(request) != principal:
        raise ProblemError(UNAUTHORIZED, headers={"WWW-Authenticate": "Bearer"})
    await check_account_gates(request, session, principal)
