"""Side effects of removing a chat member."""

from uuid import UUID

from sqlalchemy.ext.asyncio import AsyncSession

from campus.modules.notifications import drop_chat_mute
from campus.modules.realtime import revoke_chat_access


async def revoke_membership_access(
    session: AsyncSession, chat_id: UUID, user_id: UUID
) -> None:
    # Take the settings lock before revoking the grant. Both changes commit
    # together, and a settings edit validates access under the same lock.
    await drop_chat_mute(session, chat_id, user_id)
    await revoke_chat_access(session, chat_id, user_id)
