"""Personal chat domain: creation, membership, deduplication and delivery.

The API endpoints stay thin; the rules of the module live here so that the
worker and the tests exercise the same code:

- only an active student or employee starts a new chat; alumni and former
  employees write only in chats that already exist;
- a listing or interaction link is accepted only from a user who may see
  it, and an interaction chat only between its two parties;
- the server assigns the order number; the client UUID is stored forever
  and rejects different content, independently of the idempotency key;
- the message, its deduplication record and its outbox publication are
  written in one transaction, so a rollback publishes nothing.
"""

import base64
import hashlib
import math
import re
from collections.abc import Sequence
from typing import Any, cast
from uuid import UUID, uuid7

from sqlalchemy import delete, func, or_, select, text, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core import clock
from campus.core.config import Settings
from campus.core.i18n import N_
from campus.core.outbox import add_message
from campus.core.web import ProblemError, ProblemType
from campus.core.web.problems import NOT_FOUND
from campus.core.web.routing import member_action_actor
from campus.modules.chat.document_validation import DOCUMENT_MAX_PER_MESSAGE
from campus.modules.chat.membership import revoke_membership_access
from campus.modules.chat.models import (
    GROUP_CHATS,
    PERSONAL_KIND,
    Chat,
    ChatMember,
    ChatMessage,
    ChatMessageArchive,
    ChatMessageDedup,
    ChatMessageHistory,
    ChatMessageReaction,
    ChatMessageSnapshot,
    ChatMessageSnapshotPhoto,
    ChatMessageVersion,
    ChatReadState,
)
from campus.modules.chat.voice_pcm import VoicePcm
from campus.modules.files import CHAT_DOCUMENT, CHAT_VOICE, File
from campus.modules.identity import User, active_block, serialize_contact_pair
from campus.modules.listings import (
    RELATED_INTERACTION_STATUSES,
    Interaction,
    Listing,
    can_contact,
    readable,
)
from campus.modules.notifications import CHAT_MESSAGE_RECEIVED, notify
from campus.modules.realtime import grant_chat_access
from campus.modules.university import AccountType

MESSAGE_TOPIC = "chat.message"
READ_TOPIC = "chat.read"
PEER_READ_TOPIC = "chat.peer_read"
PRESENCE_TOPIC = "chat.presence"
ACTIVE_ACCOUNT_TYPES = (AccountType.STUDENT, AccountType.EMPLOYEE)

CHAT_NOT_FOUND = ProblemType(
    "chat_not_found",
    404,
    N_("Chat not found"),
    N_("The chat does not exist or you are not a member."),
)
CHAT_FORBIDDEN = ProblemType(
    "chat_forbidden",
    403,
    N_("This action is not allowed."),
    N_("Personal messaging with this user is not available."),
)
CHAT_GROUP_MANAGED = ProblemType(
    "chat_group_managed",
    409,
    N_("Group membership is managed by the listing."),
    N_(
        "A group chat member leaves by cancelling participation in the event"
        " or the purchase."
    ),
)
CHAT_SELF = ProblemType("chat_self", 422, N_("A chat must have two different members."))
CHAT_LINK_INVALID = ProblemType(
    "chat_link_invalid",
    422,
    N_("The listing and the interaction do not belong together."),
)
CHAT_MESSAGE_INVALID = ProblemType(
    "chat_message_invalid", 422, N_("The message text is empty or too long.")
)
CHAT_MESSAGE_CONFLICT = ProblemType(
    "chat_message_conflict",
    409,
    N_("The message identifier is already used."),
    N_("The same client message identifier carries different content."),
)
CHAT_RATE_LIMITED = ProblemType(
    "chat_rate_limited", 429, N_("Too many messages. Try again later.")
)
CHAT_SEARCH_INVALID = ProblemType(
    "chat_search_invalid",
    422,
    N_("Invalid search query."),
    N_("The search query must be at most {max_length} characters."),
)

CHAT_MESSAGE_DELETED = ProblemType(
    "chat_message_deleted",
    409,
    N_("The message is deleted."),
    N_("A deleted message cannot be edited."),
)
CHAT_PHOTO_INVALID = ProblemType(
    "chat_photo_invalid",
    422,
    N_("Invalid chat photo."),
    N_("A photo must be ready, belong to this chat and not be attached yet."),
)
CHAT_PHOTO_EXPIRED = ProblemType(
    "chat_photo_expired",
    409,
    N_("The photo upload expired."),
    N_("Request a new chat photo upload."),
)


def canonical_pair(first: UUID, second: UUID) -> tuple[UUID, UUID]:
    """The pair as stored: the smaller UUID first, so the index is stable."""
    return (first, second) if first < second else (second, first)


FINGERPRINT_VERSION = "v1"


def content_hash(text_value: str) -> str:
    """SHA-256 of the text; the durable text identity of a dedup row."""
    return hashlib.sha256(text_value.encode()).hexdigest()


def body_fingerprint(
    text_hash: str,
    reply_to_id: UUID | None,
    photo_ids: Sequence[UUID],
    document_ids: Sequence[UUID] = (),
) -> str:
    """Fingerprint of the whole message body: text hash, quote and photos.

    The text enters through its SHA-256, not its plaintext, so the same
    fingerprint can be backfilled for a row whose message was already
    edited or deleted. The quote is either a canonical UUID or ``-``, and
    the ordered photo UUIDs are comma-separated; UUID text never contains
    a delimiter, so the representation is unambiguous. The base64url
    encoding without padding keeps the versioned value inside the
    ``String(64)`` column.
    """
    quote = "-" if reply_to_id is None else str(reply_to_id)
    photos = ",".join(str(photo_id) for photo_id in photo_ids)
    canonical = f"{text_hash}|{quote}|{photos}"
    version = FINGERPRINT_VERSION
    if document_ids:
        version = "v2"
        canonical += "|" + ",".join(map(str, document_ids))
    encoded = base64.urlsafe_b64encode(
        hashlib.sha256(canonical.encode()).digest()
    ).rstrip(b"=")
    return f"{version}:{encoded.decode('ascii')}"


def message_snippet(text_value: str, query: str, limit: int) -> str:
    """A bounded excerpt around the first query word of a search hit.

    The snippet is plain text: the client highlights the query itself. It
    never exceeds ``limit`` characters plus the two ellipsis characters.
    """
    collapsed = " ".join(text_value.split())
    if len(collapsed) <= limit:
        return collapsed
    folded = collapsed.casefold()
    positions = [
        folded.find(word.casefold()) for word in re.findall(r"\w+", query) if word
    ]
    hit = min((position for position in positions if position >= 0), default=0)
    start = max(0, hit - limit // 3)
    end = min(len(collapsed), start + limit)
    if end - start < limit:
        start = max(0, end - limit)
    snippet = collapsed[start:end].strip()
    if start:
        snippet = "…" + snippet
    if end < len(collapsed):
        snippet += "…"
    return snippet


StoredMessage = ChatMessage | ChatMessageArchive


def message_payload(
    message: StoredMessage, *, action: str = "created"
) -> dict[str, Any]:
    """Realtime wakeup for a stored message; clients load history through the API.

    The payload deliberately carries identifiers only. A queued edit or
    delete must not publish text that the API has already hidden, and an
    outbox row must not become a copy of a version that expires after the
    retention window.
    """
    return {
        "action": action,
        "chat_id": str(message.chat_id),
        "message_id": str(message.id),
        "client_id": str(message.client_id),
        "sender_id": str(message.sender_id),
        "sequence": message.sequence,
        "reply_to_id": str(message.reply_to_id) if message.reply_to_id else None,
        "version": message.version,
        "created_at": message.created_at.isoformat(),
    }


async def stored_message_by_id(
    session: AsyncSession, message_id: UUID
) -> StoredMessage | None:
    """Load a message from the active or archive partition, without a lock."""
    for model in (ChatMessage, ChatMessageArchive):
        message = await session.scalar(select(model).where(model.id == message_id))
        if message is not None:
            return cast(StoredMessage, message)
    return None


async def locked_stored_message(
    session: AsyncSession, message_id: UUID, *, chat_id: UUID | None = None
) -> StoredMessage | None:
    """Lock the exact message, whichever partition currently stores it."""
    for model in (ChatMessage, ChatMessageArchive):
        query = select(model).where(model.id == message_id)
        if chat_id is not None:
            query = query.where(model.chat_id == chat_id)
        message = await session.scalar(query.with_for_update())
        if message is not None:
            return cast(StoredMessage, message)
    return None


async def visible_message(
    session: AsyncSession, chat_id: UUID, message_id: UUID
) -> ChatMessageHistory | None:
    """A message the chat may quote: not deleted and in this chat."""
    return await session.scalar(
        select(ChatMessageHistory).where(
            ChatMessageHistory.id == message_id,
            ChatMessageHistory.chat_id == chat_id,
            ChatMessageHistory.deleted_at.is_(None),
        )
    )


async def readable_message(
    session: AsyncSession, message_id: UUID, user_id: UUID
) -> ChatMessageHistory | None:
    """Read a live or archived message through the caller's active membership."""
    return await session.scalar(
        select(ChatMessageHistory)
        .join(ChatMember, ChatMember.chat_id == ChatMessageHistory.chat_id)
        .where(
            ChatMessageHistory.id == message_id,
            ChatMessageHistory.deleted_at.is_(None),
            ChatMember.user_id == user_id,
            ChatMember.left_at.is_(None),
        )
    )


async def message_photos(
    session: AsyncSession,
    message_id: UUID,
    *,
    for_evidence: bool = False,
    for_share: bool = False,
) -> list[File]:
    """Ready photos of a message in display order.

    ``for_evidence`` is used only by the member-scoped complaint evidence
    endpoint: ordinary history calls it with ``False`` and callers never see
    photos of a deleted message. ``for_share`` makes the snapshot copy wait
    for a concurrent purge instead of recording keys of deleted objects.
    """
    query = select(File).where(
        File.message_id == message_id,
        File.purpose == "chat_photo",
        File.status == "ready",
    )
    if not for_evidence:
        query = query.join(
            ChatMessageHistory, ChatMessageHistory.id == File.message_id
        ).where(ChatMessageHistory.deleted_at.is_(None))
    if for_share:
        query = query.with_for_update(read=True, of=File)
    return list(await session.scalars(query.order_by(File.message_position, File.id)))


INVALID_DOCUMENTS = ProblemType(
    "chat-message-documents-invalid",
    409,
    N_("Chat documents are not available to send"),
)


async def lock_message_files(
    session: AsyncSession,
    chat_id: UUID,
    owner_id: UUID,
    photo_ids: Sequence[UUID],
    document_ids: Sequence[UUID],
) -> tuple[list[File], list[File]]:
    """Lock the combined ID set in one order; return caller order separately."""
    requested = [*photo_ids, *document_ids]
    if not requested:
        return [], []
    if len(set(requested)) != len(requested):
        raise ProblemError(INVALID_DOCUMENTS if document_ids else CHAT_PHOTO_INVALID)
    rows = await session.scalars(
        select(File)
        .where(
            File.id.in_(requested),
            File.owner_id == owner_id,
            File.chat_id == chat_id,
            File.status == "ready",
            File.message_id.is_(None),
            File.expires_at > clock.now(),
        )
        .order_by(File.id)
        .with_for_update()
    )
    by_id = {file.id: file for file in rows}
    groups: list[list[File]] = []
    for ids, purpose, problem in (
        (photo_ids, "chat_photo", CHAT_PHOTO_INVALID),
        (document_ids, CHAT_DOCUMENT, INVALID_DOCUMENTS),
    ):
        result: list[File] = []
        for file_id in ids:
            file = by_id.get(file_id)
            if (
                file is None
                or file.purpose != purpose
                or file.expires_at <= clock.now()
            ):
                raise ProblemError(problem)
            result.append(file)
        groups.append(result)
    return groups[0], groups[1]


def _version_row(
    message: StoredMessage, kind: str, *, now: Any, retention: Any
) -> ChatMessageVersion:
    return ChatMessageVersion(
        chat_id=message.chat_id,
        message_id=message.id,
        version=message.version,
        kind=kind,
        text=message.text,
        created_at=now,
        purge_at=now + retention,
    )


async def require_membership(
    session: AsyncSession, chat_id: UUID, user_id: UUID, *, lock: bool = False
) -> Chat:
    """The chat if ``user_id`` is an active member; otherwise hide it with 404.

    ``lock`` serializes a send with leaving and retention cleanup: the chat
    row is locked before the membership is checked, so a member cannot send
    after their leave transaction commits. No role grants access to somebody
    else's chat: moderators and administrators use the separate complaint and
    dispute entry points.
    """
    query = (
        select(Chat)
        .join(ChatMember, ChatMember.chat_id == Chat.id)
        .where(
            Chat.id == chat_id,
            ChatMember.user_id == user_id,
            ChatMember.left_at.is_(None),
        )
    )
    if lock:
        query = query.with_for_update(of=Chat)
    chat = await session.scalar(query)
    if chat is None:
        raise ProblemError(CHAT_NOT_FOUND)
    return chat


async def unread_messages(
    session: AsyncSession, *, chat_id: UUID, user_id: UUID, after_sequence: int
) -> int:
    """Visible messages of other members after the cursor.

    The count is derived from the cursor, never stored, so it cannot drift
    from the read position. An own message is read by definition and a
    deleted one is not shown at all, so neither is counted.
    """
    count = await session.scalar(
        select(func.count())
        .select_from(ChatMessageHistory)
        .where(
            ChatMessageHistory.chat_id == chat_id,
            ChatMessageHistory.sequence > after_sequence,
            ChatMessageHistory.sender_id != user_id,
            ChatMessageHistory.deleted_at.is_(None),
        )
    )
    return int(count or 0)


async def chat_read_states(
    session: AsyncSession, *, chat_ids: Sequence[UUID], user_id: UUID
) -> dict[UUID, tuple[int, int]]:
    """Read the cursor and the corresponding count in the same SQL snapshot."""
    if not chat_ids:
        return {}
    cursor = func.coalesce(ChatReadState.last_read_sequence, 0)
    rows = await session.execute(
        select(Chat.id, cursor, func.count(ChatMessageHistory.id))
        .outerjoin(
            ChatReadState,
            (ChatReadState.chat_id == Chat.id) & (ChatReadState.user_id == user_id),
        )
        .outerjoin(
            ChatMessageHistory,
            (ChatMessageHistory.chat_id == Chat.id)
            & (ChatMessageHistory.sequence > cursor)
            & (ChatMessageHistory.sender_id != user_id)
            & ChatMessageHistory.deleted_at.is_(None),
        )
        .where(Chat.id.in_(chat_ids))
        .group_by(Chat.id, ChatReadState.last_read_sequence)
    )
    states = dict.fromkeys(chat_ids, (0, 0))
    states.update(
        (chat_id, (int(position), int(unread))) for chat_id, position, unread in rows
    )
    return states


def personal_peer(chat: Chat, user_id: UUID) -> UUID | None:
    if chat.kind == PERSONAL_KIND:
        if chat.user_low_id == user_id:
            return chat.user_high_id
        if chat.user_high_id == user_id:
            return chat.user_low_id
    return None


async def receipt_allowed(
    session: AsyncSession, chat: Chat, reader_id: UUID, author_id: UUID
) -> bool:
    """Check the membership and contact policy for the receipt's direction."""
    participants = (reader_id, author_id)
    active_count = await session.scalar(
        select(func.count())
        .select_from(ChatMember)
        .where(
            ChatMember.chat_id == chat.id,
            ChatMember.user_id.in_(participants),
            ChatMember.left_at.is_(None),
        )
    )
    return (
        active_count == len(participants)
        and await can_contact(
            session,
            reader_id,
            author_id,
            linked=chat.listing_id is not None or chat.interaction_id is not None,
        )
        and await active_block(session, reader_id) is None
        and await active_block(session, author_id) is None
    )


async def peer_read_through(
    session: AsyncSession, chat: Chat, author_id: UUID
) -> int | None:
    reader_id = personal_peer(chat, author_id)
    if reader_id is None:
        return None
    sequence = await session.scalar(
        select(ChatReadState.confirmed_read_sequence).where(
            ChatReadState.chat_id == chat.id,
            ChatReadState.user_id == reader_id,
        )
    )
    if sequence is not None and await receipt_allowed(
        session, chat, reader_id, author_id
    ):
        return sequence
    return None


async def record_peer_receipt(
    session: AsyncSession, chat: Chat, reader_id: UUID, author_id: UUID, through: int
) -> None:
    if not await receipt_allowed(session, chat, reader_id, author_id):
        return
    sequence = await session.scalar(
        select(ChatMessageHistory.sequence)
        .where(
            ChatMessageHistory.chat_id == chat.id,
            ChatMessageHistory.sender_id == author_id,
            ChatMessageHistory.sequence <= through,
            ChatMessageHistory.deleted_at.is_(None),
        )
        .order_by(ChatMessageHistory.sequence.desc())
        .limit(1)
    )
    if sequence is None:
        return
    advanced = await session.scalar(
        update(ChatReadState)
        .where(
            ChatReadState.chat_id == chat.id,
            ChatReadState.user_id == reader_id,
            or_(
                ChatReadState.confirmed_read_sequence.is_(None),
                ChatReadState.confirmed_read_sequence < sequence,
            ),
        )
        .values(confirmed_read_sequence=sequence)
        .returning(ChatReadState.confirmed_read_sequence)
    )
    if advanced is not None:
        add_message(
            session,
            PEER_READ_TOPIC,
            {"chat_id": str(chat.id), "author_id": str(author_id)},
        )


async def mark_chat_read(
    session: AsyncSession, *, chat_id: UUID, user_id: UUID, through_id: UUID
) -> tuple[int, int]:
    """Move the caller's cursor to ``through_id`` and return its unread count.

    Only a member may move their own cursor, and the message must belong to
    the same chat: a message of another chat and a nonexistent one both hide
    as ``404``. The upsert takes the maximum in one statement, so a delayed
    request of a second device cannot move the cursor back and two parallel
    marks converge on the larger position. The committed
    position is announced to the member's other devices through the outbox.
    """
    chat = await require_membership(session, chat_id, user_id)
    author_id = personal_peer(chat, user_id)
    if author_id is not None:
        # Use the same lock order as sending a personal message.
        await serialize_contact_pair(session, user_id, author_id)
        chat = await require_membership(session, chat_id, user_id, lock=True)
    sequence = await session.scalar(
        select(ChatMessageHistory.sequence).where(
            ChatMessageHistory.id == through_id,
            ChatMessageHistory.chat_id == chat_id,
        )
    )
    if sequence is None:
        raise ProblemError(NOT_FOUND)
    now = clock.now()
    statement = insert(ChatReadState).values(
        chat_id=chat_id,
        user_id=user_id,
        last_read_sequence=sequence,
        updated_at=now,
    )
    cursor = await session.scalar(
        statement.on_conflict_do_update(
            index_elements=[ChatReadState.chat_id, ChatReadState.user_id],
            set_={
                "last_read_sequence": func.greatest(
                    ChatReadState.last_read_sequence,
                    statement.excluded.last_read_sequence,
                ),
                "updated_at": statement.excluded.updated_at,
            },
        ).returning(ChatReadState.last_read_sequence)
    )
    if cursor is None:  # pragma: no cover - INSERT RETURNING always returns
        msg = "the read cursor was not stored"
        raise RuntimeError(msg)
    unread = await unread_messages(
        session, chat_id=chat_id, user_id=user_id, after_sequence=int(cursor)
    )
    add_message(
        session,
        READ_TOPIC,
        {
            "chat_id": str(chat_id),
            "user_id": str(user_id),
            "last_read_sequence": int(cursor),
            "unread_count": unread,
            "occurred_at": now.isoformat(),
        },
    )
    if author_id is not None:
        await record_peer_receipt(session, chat, user_id, author_id, sequence)
    return int(cursor), unread


async def find_pair_chat(  # noqa: PLR0913
    session: AsyncSession,
    low: UUID,
    high: UUID,
    listing_id: UUID | None,
    interaction_id: UUID | None,
    *,
    lock: bool = False,
) -> Chat | None:
    """The chat that already represents this pair and link, if any.

    ``lock`` waits for a concurrent leave or retention cleanup of this chat;
    if the cleanup won, the lookup returns no row and creation starts a new
    dialog instead of resurrecting a deleted one.
    """
    query = select(Chat).where(
        Chat.kind == "personal",
        Chat.user_low_id == low,
        Chat.user_high_id == high,
    )
    if interaction_id is not None:
        query = query.where(Chat.interaction_id == interaction_id)
    elif listing_id is not None:
        query = query.where(
            Chat.listing_id == listing_id, Chat.interaction_id.is_(None)
        )
    else:
        query = query.where(Chat.listing_id.is_(None), Chat.interaction_id.is_(None))
    if lock:
        query = query.with_for_update(of=Chat)
    return await session.scalar(query)


async def active_members(session: AsyncSession, chat_id: UUID) -> list[ChatMember]:
    """Memberships that still grant access, with their rows locked."""
    return list(
        await session.scalars(
            select(ChatMember)
            .where(ChatMember.chat_id == chat_id, ChatMember.left_at.is_(None))
            .with_for_update()
        )
    )


async def ensure_member(session: AsyncSession, chat: Chat, user_id: UUID) -> ChatMember:
    """Make ``user_id`` an active member of ``chat`` and cancel retention.

    The caller holds the chat row lock. An existing left membership keeps its
    row (and the history), only ``left_at`` is cleared and the channel grant
    is activated again. The empty-chat clock is cleared for both a new and a
    returning member.
    """
    member = await session.get(ChatMember, (chat.id, user_id), with_for_update=True)
    if member is None:
        member = ChatMember(chat_id=chat.id, user_id=user_id, joined_at=clock.now())
        session.add(member)
    else:
        member.left_at = None
    chat.empty_since = None
    await grant_chat_access(session, chat.id, user_id)
    return member


async def leave_chat(session: AsyncSession, chat_id: UUID, user_id: UUID) -> bool:
    """Leave a personal chat; the last active member starts its retention.

    The membership row stays, so the same dialog and its history are
    restored by a later creation. Repeating the request is a no-op and
    returns ``False``. A user without any membership row gets 404.

    A group chat is not left directly: its membership is derived from the
    accepted participation, so the domain operation that ends the
    participation is the only way out. A removed participant has no access
    to the group and gets the same 404 as an outsider.
    """
    chat = await session.scalar(
        select(Chat).where(Chat.id == chat_id).with_for_update(of=Chat)
    )
    member = await session.scalar(
        select(ChatMember)
        .where(ChatMember.chat_id == chat_id, ChatMember.user_id == user_id)
        .with_for_update()
    )
    if (
        chat is None
        or member is None
        or (chat.kind in GROUP_CHATS and member.left_at is not None)
    ):
        raise ProblemError(CHAT_NOT_FOUND)
    if chat.kind in GROUP_CHATS:
        raise ProblemError(CHAT_GROUP_MANAGED)
    if member.left_at is not None:
        return False
    now = clock.now()
    member.left_at = now
    await revoke_membership_access(session, chat_id, user_id)
    remaining = await session.scalar(
        select(func.count())
        .select_from(ChatMember)
        .where(ChatMember.chat_id == chat_id, ChatMember.left_at.is_(None))
    )
    if not remaining:
        chat.empty_since = now
    chat.updated_at = now
    return True


async def check_link(
    session: AsyncSession,
    creator: User,
    recipient_id: UUID,
    listing_id: UUID | None,
    interaction_id: UUID | None,
) -> UUID | None:
    """Validate the link and return the listing id to store.

    A link never grants access to the object it names: the creator must be
    able to read the listing now, and an interaction chat is possible only
    for the two parties of that interaction. A listing chat additionally
    needs the recipient to be the author or a participant with a started
    interaction, so an arbitrary third user cannot be attached to a listing.
    """
    if interaction_id is not None:
        interaction = await session.get(Interaction, interaction_id)
        if interaction is None:
            raise ProblemError(NOT_FOUND)
        listing = await session.get(Listing, interaction.listing_id)
        if listing is None:
            raise ProblemError(NOT_FOUND)
        parties = {interaction.participant_id, listing.author_id}
        if creator.id not in parties or recipient_id not in parties:
            raise ProblemError(NOT_FOUND)
        if interaction.status not in RELATED_INTERACTION_STATUSES:
            raise ProblemError(NOT_FOUND)
        if listing_id is not None and listing_id != interaction.listing_id:
            raise ProblemError(CHAT_LINK_INVALID)
        return interaction.listing_id
    if listing_id is not None:
        listing = await readable(session, listing_id, creator)
        if listing.author_id == creator.id:
            participant = await session.scalar(
                select(Interaction.id)
                .where(
                    Interaction.listing_id == listing.id,
                    Interaction.participant_id == recipient_id,
                    Interaction.status.in_(RELATED_INTERACTION_STATUSES),
                )
                .limit(1)
            )
            if participant is None:
                raise ProblemError(NOT_FOUND)
        elif recipient_id != listing.author_id:
            raise ProblemError(NOT_FOUND)
        return listing_id
    return None


async def create_personal_chat(
    session: AsyncSession,
    *,
    creator_id: UUID,
    recipient_id: UUID,
    listing_id: UUID | None = None,
    interaction_id: UUID | None = None,
) -> tuple[Chat, bool]:
    """Create the personal chat of two users, or return the existing one.

    The second result says whether this call created the chat. Repeating a
    creation (also concurrently) returns the stored chat instead of a
    duplicate: the partial unique indexes of :class:`Chat` decide.
    """
    if creator_id == recipient_id:
        raise ProblemError(CHAT_SELF)
    creator = await session.get(User, creator_id)
    recipient = await session.get(User, recipient_id)
    if creator is None or recipient is None:
        raise ProblemError(NOT_FOUND)
    if creator.account_type not in ACTIVE_ACCOUNT_TYPES:
        raise ProblemError(CHAT_FORBIDDEN)
    linked_listing_id = await check_link(
        session, creator, recipient_id, listing_id, interaction_id
    )
    await serialize_contact_pair(session, creator_id, recipient_id)
    if not await can_contact(
        session,
        creator_id,
        recipient_id,
        linked=interaction_id is not None or linked_listing_id is not None,
    ):
        raise ProblemError(CHAT_FORBIDDEN)
    low, high = canonical_pair(creator_id, recipient_id)
    existing = await find_pair_chat(
        session, low, high, linked_listing_id, interaction_id, lock=True
    )
    if existing is not None:
        await ensure_member(session, existing, creator_id)
        return existing, False
    now = clock.now()
    # One statement claims the pair: a concurrent creation conflicts on the
    # partial unique index and gets no row back, so it returns the stored
    # chat below instead of failing the request.
    created_id = await session.scalar(
        insert(Chat)
        .values(
            kind=PERSONAL_KIND,
            user_low_id=low,
            user_high_id=high,
            listing_id=linked_listing_id,
            interaction_id=interaction_id,
            last_sequence=0,
            created_at=now,
            updated_at=now,
        )
        .on_conflict_do_nothing()
        .returning(Chat.id)
    )
    if created_id is None:
        stored = await find_pair_chat(
            session, low, high, linked_listing_id, interaction_id, lock=True
        )
        if stored is None:  # pragma: no cover - the unique index guarantees it
            msg = "the conflicting chat is not visible"
            raise RuntimeError(msg)
        await ensure_member(session, stored, creator_id)
        return stored, False
    chat = await session.get_one(Chat, created_id)
    for member_id in (low, high):
        session.add(ChatMember(chat_id=chat.id, user_id=member_id))
        await grant_chat_access(session, chat.id, member_id)
    return chat, True


async def serialize_sender(session: AsyncSession, sender_id: UUID) -> None:
    """Queue this sender's requests, so the limit and dedup see committed rows."""
    await session.execute(
        text("SELECT pg_advisory_xact_lock(hashtextextended(:key, 0))"),
        {"key": f"chat-message:{sender_id}"},
    )


async def check_rate_limit(
    session: AsyncSession, sender_id: UUID, settings: Settings
) -> None:
    """Refuse the message when the user's window is full.

    Call it while holding :func:`serialize_sender` of the sender: concurrent
    requests of one user then count committed messages in turn. Only stored
    messages are counted, so a failed request or a replay consumes nothing.
    """
    now = clock.now()
    window_start = now - settings.chat_message_window
    sent = await session.scalar(
        select(func.count())
        .select_from(ChatMessageHistory)
        .where(
            ChatMessageHistory.sender_id == sender_id,
            ChatMessageHistory.created_at > window_start,
        )
    )
    if sent is None or sent < settings.chat_message_limit:
        return
    oldest = await session.scalar(
        select(func.min(ChatMessageHistory.created_at)).where(
            ChatMessageHistory.sender_id == sender_id,
            ChatMessageHistory.created_at > window_start,
        )
    )
    retry = 1
    if oldest is not None:
        retry = max(
            1,
            math.ceil((oldest + settings.chat_message_window - now).total_seconds()),
        )
    raise ProblemError(CHAT_RATE_LIMITED, headers={"Retry-After": str(retry)})


async def stored_message(
    session: AsyncSession, dedup: ChatMessageDedup
) -> ChatMessageHistory:
    """Load the message recorded by ``dedup``, active or archived.

    The union view makes the replay of an old client UUID independent of the
    partition that currently stores the row.
    """
    message = await session.scalar(
        select(ChatMessageHistory).where(
            ChatMessageHistory.id == dedup.message_id,
            ChatMessageHistory.created_at == dedup.message_created_at,
        )
    )
    if message is None:  # pragma: no cover - written in one transaction
        raise ProblemError(CHAT_NOT_FOUND)
    return message


def replay_matches(
    dedup: ChatMessageDedup, *, sender_id: UUID, text_hash: str, fingerprint: str
) -> bool:
    """Whether a repeated request is exactly the body the dedup row recorded.

    New rows carry the full-body fingerprint, so a change of the quote, the
    photo set or the photo order is rejected even after the message was
    edited, deleted or archived.

    A row without a fingerprint predates #356 and its attachment metadata
    could not be restored by the migration, or the stored message was
    already gone. Its old hash still identifies the text, but the full body
    is unknowable, so the replay fails closed instead of accepting a body
    that might have lost attachments.
    """
    return (
        dedup.sender_id == sender_id
        and dedup.content_hash == text_hash
        and dedup.content_fingerprint is not None
        and dedup.content_fingerprint == fingerprint
    )


async def require_send_destination(  # noqa: PLR0913 - destination lock variants
    session: AsyncSession,
    chat_id: UUID,
    sender_id: UUID,
    *,
    lock: bool = True,
    additional_chat: UUID | None = None,
    nonkey_lock: bool = False,
) -> None:
    """The ordinary destination membership and contact policy.

    Forwarding also serializes two chats in stable order, after taking
    the destination contact pair. No parent key changes in that branch,
    so the chat locks must remain compatible with foreign-key checks.
    """
    chat = await require_membership(session, chat_id, sender_id)
    recipient_id = personal_peer(chat, sender_id)
    if chat.kind == PERSONAL_KIND and recipient_id is None:
        raise ProblemError(CHAT_NOT_FOUND)
    if lock and recipient_id is not None:
        await serialize_contact_pair(session, sender_id, recipient_id)
    if additional_chat is not None:
        required = {chat_id, additional_chat}
        locked = set(
            await session.scalars(
                select(Chat.id)
                .where(Chat.id.in_(required))
                .order_by(Chat.id)
                .with_for_update(of=Chat, key_share=True)
            )
        )
        if locked != required:
            raise ProblemError(CHAT_NOT_FOUND)
        # New statement after waiting for both chat locks.
        chat = await require_membership(session, chat_id, sender_id)
    elif lock and nonkey_lock:
        if (
            await session.scalar(
                select(Chat.id)
                .where(Chat.id == chat_id)
                .with_for_update(of=Chat, key_share=True)
            )
            is None
        ):
            raise ProblemError(CHAT_NOT_FOUND)
        chat = await require_membership(session, chat_id, sender_id)
    elif lock:
        chat = await require_membership(session, chat_id, sender_id, lock=True)
    if recipient_id is not None and not await can_contact(
        session,
        sender_id,
        recipient_id,
        linked=chat.listing_id is not None or chat.interaction_id is not None,
    ):
        raise ProblemError(CHAT_FORBIDDEN)


def voice_fingerprint(voice_id: UUID) -> str:
    """Separate durable namespace; legacy v1/v2 optional media stays unchanged."""
    digest = hashlib.sha256(voice_id.bytes).digest()
    encoded = base64.urlsafe_b64encode(digest).rstrip(b"=").decode("ascii")
    return f"v3-voice:{encoded}"


async def _locked_voice_for_send(
    session: AsyncSession,
    chat_id: UUID,
    sender_id: UUID,
    voice_id: UUID,
    *,
    linked_message: UUID | None = None,
) -> File:
    file = await session.scalar(
        select(File)
        .where(
            File.id == voice_id,
            File.chat_id == chat_id,
            File.owner_id == sender_id,
            File.purpose == CHAT_VOICE,
            File.status == "ready",
            File.voice_digest.is_not(None),
        )
        .with_for_update(of=File, read=linked_message is not None)
        .execution_options(populate_existing=True)
    )
    if file is None or file.message_id != linked_message:
        raise ProblemError(NOT_FOUND)
    try:
        VoicePcm(file.size)
    except ValueError as error:
        raise ProblemError(NOT_FOUND) from error
    if linked_message is not None:
        if file.message_position != 0:
            raise ProblemError(NOT_FOUND)
    else:
        now = clock.now()
        if file.upload_expires_at <= now or file.expires_at <= now:
            raise ProblemError(NOT_FOUND)
    return file


async def _validate_live_voice_replay(
    session: AsyncSession, dedup: ChatMessageDedup, voice_id: UUID
) -> ChatMessageHistory:
    # Lock in the same Message -> File order as soft deletion. This check may
    # deny an old delivery receipt but never changes that earlier message.
    for model in (ChatMessage, ChatMessageArchive):
        live_id = await session.scalar(
            select(model.id)
            .where(
                model.id == dedup.message_id,
                model.chat_id == dedup.chat_id,
                model.created_at == dedup.message_created_at,
                model.deleted_at.is_(None),
                model.has_voice,
            )
            .with_for_update(of=model, read=True)
        )
        if live_id is not None:
            break
    else:
        raise ProblemError(NOT_FOUND)
    await _locked_voice_for_send(
        session,
        dedup.chat_id,
        dedup.sender_id,
        voice_id,
        linked_message=live_id,
    )
    return await stored_message(session, dedup)


async def require_current_voice_send_replay(
    session: AsyncSession,
    *,
    chat_id: UUID,
    sender_id: UUID,
    client_id: UUID,
    voice_id: UUID,
) -> ChatMessageHistory:
    """Reauthorize a saved HTTP success; never store if its dedup row is absent."""
    await require_send_destination(session, chat_id, sender_id, nonkey_lock=True)
    await serialize_sender(session, sender_id)
    row = await session.scalar(
        select(ChatMessageDedup).where(
            ChatMessageDedup.chat_id == chat_id,
            ChatMessageDedup.client_id == client_id,
        )
    )
    if row is None or not replay_matches(
        row,
        sender_id=sender_id,
        text_hash=content_hash(""),
        fingerprint=voice_fingerprint(voice_id),
    ):
        raise ProblemError(NOT_FOUND)
    return await _validate_live_voice_replay(session, row, voice_id)


async def post_message(  # noqa: PLR0913 - ordinary message inputs
    session: AsyncSession,
    *,
    chat_id: UUID,
    sender_id: UUID,
    client_id: UUID,
    text: str,
    settings: Settings,
    reply_to_id: UUID | None = None,
    photo_ids: Sequence[UUID] | None = None,
    document_ids: Sequence[UUID] = (),
    voice_id: UUID | None = None,
) -> tuple[ChatMessage | ChatMessageHistory, bool]:
    """Authorize and store an ordinary message with its existing dedup format."""
    await require_send_destination(
        session, chat_id, sender_id, nonkey_lock=voice_id is not None
    )
    return await store_authorized_message(
        session,
        chat_id=chat_id,
        sender_id=sender_id,
        client_id=client_id,
        text=text,
        settings=settings,
        reply_to_id=reply_to_id,
        photo_ids=photo_ids,
        document_ids=document_ids,
        voice_id=voice_id,
    )


async def store_authorized_message(  # noqa: PLR0912, PLR0913 - message workflow
    session: AsyncSession,
    *,
    chat_id: UUID,
    sender_id: UUID,
    client_id: UUID,
    text: str,
    settings: Settings,
    reply_to_id: UUID | None = None,
    photo_ids: Sequence[UUID] | None = None,
    document_ids: Sequence[UUID] = (),
    forward_fingerprint: str | None = None,
    voice_id: UUID | None = None,
) -> tuple[ChatMessage | ChatMessageHistory, bool]:
    """Store once while holding the authorized destination chat row lock."""
    if voice_id is not None and (
        text != ""
        or reply_to_id is not None
        or photo_ids
        or document_ids
        or forward_fingerprint is not None
        or member_action_actor.get() is not None
    ):
        raise ProblemError(CHAT_MESSAGE_INVALID)
    if (not text.strip() and not document_ids and voice_id is None) or len(
        text
    ) > settings.chat_message_max_length:
        raise ProblemError(CHAT_MESSAGE_INVALID)
    await serialize_sender(session, sender_id)
    photo_ids = list(photo_ids or [])
    text_hash = content_hash(text)
    fingerprint = (
        voice_fingerprint(voice_id)
        if voice_id is not None
        else forward_fingerprint
        or body_fingerprint(text_hash, reply_to_id, photo_ids, document_ids)
    )
    existing = await session.scalar(
        select(ChatMessageDedup).where(
            ChatMessageDedup.chat_id == chat_id,
            ChatMessageDedup.client_id == client_id,
        )
    )
    if existing is not None:
        if not replay_matches(
            existing,
            sender_id=sender_id,
            text_hash=text_hash,
            fingerprint=fingerprint,
        ):
            raise ProblemError(CHAT_MESSAGE_CONFLICT)
        if voice_id is not None:
            return await _validate_live_voice_replay(session, existing, voice_id), False
        return await stored_message(session, existing), False
    if reply_to_id is not None:
        quoted = await visible_message(session, chat_id, reply_to_id)
        if quoted is None or quoted.has_voice:
            raise ProblemError(NOT_FOUND)
    if len(photo_ids) > settings.chat_photo_limit:
        raise ProblemError(CHAT_PHOTO_INVALID)
    if len(document_ids) > DOCUMENT_MAX_PER_MESSAGE:
        raise ProblemError(INVALID_DOCUMENTS)
    photos, documents = await lock_message_files(
        session, chat_id, sender_id, photo_ids, document_ids
    )
    voice = (
        await _locked_voice_for_send(session, chat_id, sender_id, voice_id)
        if voice_id is not None
        else None
    )
    await check_rate_limit(session, sender_id, settings)
    now = clock.now()
    # The row lock serializes the counter; the number is committed with the
    # message, so it orders messages by commit, not by a device clock.
    sequence = await session.scalar(
        update(Chat)
        .where(Chat.id == chat_id)
        .values(last_sequence=Chat.last_sequence + 1, updated_at=now)
        .returning(Chat.last_sequence)
    )
    if sequence is None:
        raise ProblemError(CHAT_NOT_FOUND)
    message_id = uuid7()
    claimed = await session.scalar(
        insert(ChatMessageDedup)
        .values(
            chat_id=chat_id,
            client_id=client_id,
            sender_id=sender_id,
            sequence=sequence,
            message_id=message_id,
            message_created_at=now,
            content_hash=text_hash,
            content_fingerprint=fingerprint,
            created_at=now,
        )
        .on_conflict_do_nothing()
        .returning(ChatMessageDedup.client_id)
    )
    if claimed is None:
        # Another sender used the same UUID in this chat; the order number
        # taken above stays unused, which is a gap, not a duplicate.
        stored = await session.scalar(
            select(ChatMessageDedup).where(
                ChatMessageDedup.chat_id == chat_id,
                ChatMessageDedup.client_id == client_id,
            )
        )
        if stored is None or not replay_matches(
            stored,
            sender_id=sender_id,
            text_hash=text_hash,
            fingerprint=fingerprint,
        ):
            raise ProblemError(CHAT_MESSAGE_CONFLICT)
        if voice_id is not None:
            # Defensive only: normal writers already hold the same Chat lock.
            # Do not take Message after the new-upload File lock. A fresh retry
            # can revalidate the prior live attachment in the normal order.
            raise ProblemError(CHAT_MESSAGE_CONFLICT)
        return await stored_message(session, stored), False
    message = ChatMessage(
        id=message_id,
        chat_id=chat_id,
        sender_id=sender_id,
        client_id=client_id,
        sequence=sequence,
        text=text,
        reply_to_id=reply_to_id,
        version=1,
        via_assistant=member_action_actor.get() == sender_id,
        has_documents=bool(documents),
        forwarded=forward_fingerprint is not None,
        has_voice=voice is not None,
        created_at=now,
    )
    session.add(message)
    for attachments in (photos, documents):
        for position, file in enumerate(attachments):
            file.message_id = message.id
            file.message_position = position
    if voice is not None:
        voice.message_id = message.id
        voice.message_position = 0
    add_message(session, MESSAGE_TOPIC, message_payload(message))
    recipients = set(
        await session.scalars(
            select(ChatMember.user_id).where(
                ChatMember.chat_id == chat_id,
                ChatMember.left_at.is_(None),
                ChatMember.user_id != sender_id,
            )
        )
    )
    if recipients:
        notify(
            session,
            recipients,
            "message.received",
            {"chat_id": str(chat_id), "message_sequence": sequence},
            message=CHAT_MESSAGE_RECEIVED,
            event_id=message.id,
        )
    return message, True


async def edit_message(  # noqa: PLR0913 - message fields
    session: AsyncSession,
    *,
    chat_id: UUID,
    message_id: UUID,
    editor_id: UUID,
    text: str,
    settings: Settings,
) -> tuple[StoredMessage, bool]:
    """Edit the author's message and keep the previous text hidden.

    The message row is locked, so concurrent edits and a delete serialize:
    every change stores the text it replaced and no revision is lost. A
    repeated edit with the same text is a no-op; editing a deleted message
    is a conflict.
    """
    message = await locked_stored_message(session, message_id)
    if message is None or message.chat_id != chat_id:
        raise ProblemError(NOT_FOUND)
    await require_membership(session, chat_id, editor_id)
    if message.sender_id != editor_id:
        raise ProblemError(NOT_FOUND)
    if message.deleted_at is not None:
        raise ProblemError(CHAT_MESSAGE_DELETED)
    if (
        message.has_voice
        or not text.strip()
        or len(text) > settings.chat_message_max_length
    ):
        raise ProblemError(CHAT_MESSAGE_INVALID)
    if text == message.text:
        return message, False
    now = clock.now()
    session.add(
        _version_row(
            message,
            "edit",
            now=now,
            retention=settings.chat_message_version_retention,
        )
    )
    message.text = text
    message.version += 1
    add_message(session, MESSAGE_TOPIC, message_payload(message, action="edited"))
    return message, True


async def delete_message(
    session: AsyncSession,
    *,
    chat_id: UUID,
    message_id: UUID,
    author_id: UUID,
    settings: Settings,
) -> bool:
    """Hide the author's message and keep its text as a 30-day revision.

    The base row stops carrying the text immediately: the space is a
    non-empty placeholder required by the table constraint, is not indexed
    by full-text search and is never returned by the history API. The
    hidden revision remains available only through complaint evidence.
    """
    message = await locked_stored_message(session, message_id)
    if message is None or message.chat_id != chat_id:
        raise ProblemError(NOT_FOUND)
    await require_membership(session, chat_id, author_id)
    if message.sender_id != author_id:
        raise ProblemError(NOT_FOUND)
    if message.deleted_at is not None:
        return False
    now = clock.now()
    session.add(
        _version_row(
            message,
            "delete",
            now=now,
            retention=settings.chat_message_version_retention,
        )
    )
    message.text = " "
    message.deleted_at = now
    message.version += 1
    if message.has_documents:
        documents = await session.scalars(
            select(File)
            .where(
                File.chat_id == chat_id,
                File.message_id == message_id,
                File.purpose == CHAT_DOCUMENT,
                File.status == "ready",
            )
            .order_by(File.id)
            .with_for_update()
        )
        for document in documents:
            document.status = "rejected"
            add_message(
                session, "files.cancel_chat_document", {"file_id": str(document.id)}
            )
    if message.has_voice:
        voice = await session.scalar(
            select(File)
            .where(
                File.chat_id == chat_id,
                File.message_id == message_id,
                File.purpose == CHAT_VOICE,
                File.status == "ready",
            )
            .with_for_update(of=File)
        )
        if voice is not None:
            voice.status = "rejected"
            add_message(session, "files.cancel_chat_voice", {"file_id": str(voice.id)})
    await session.execute(
        delete(ChatMessageReaction).where(
            ChatMessageReaction.chat_id == chat_id,
            ChatMessageReaction.message_id == message_id,
        )
    )
    add_message(session, MESSAGE_TOPIC, message_payload(message, action="deleted"))
    return True


async def message_evidence(
    session: AsyncSession, *, chat_id: UUID, message_id: UUID
) -> tuple[StoredMessage, list[ChatMessageVersion], list[File]] | None:
    """Hidden revisions and photos available to a complaint within 30 days."""
    message = await stored_message_by_id(session, message_id)
    if message is None or message.chat_id != chat_id:
        return None
    now = clock.now()
    versions = list(
        await session.scalars(
            select(ChatMessageVersion)
            .where(
                ChatMessageVersion.message_id == message_id,
                ChatMessageVersion.purge_at > now,
            )
            .order_by(ChatMessageVersion.version)
        )
    )
    photos = await message_photos(session, message_id, for_evidence=True)
    return message, versions, photos


async def snapshot_message(
    session: AsyncSession,
    *,
    complaint_id: UUID,
    message_id: UUID,
    version: int | None = None,
    settings: Settings,
) -> ChatMessageSnapshot:
    """Copy a message and its photos into an immutable complaint attachment.

    The copy has no foreign keys to the chat, the message or the sender, so
    deleting the chat later does not erase the evidence. A deleted message
    is captured only while its hidden revision is inside the retention
    window: after the boundary the text is erased even if the cleanup job
    has not run yet.

    ``version`` selects one revision returned by :func:`message_evidence`
    instead of the current text. The revision must still be inside its own
    retention window; an already purged revision is refused. Repeating the
    capture for the same complaint and message returns the first snapshot,
    whose ``version`` reports the revision actually preserved.
    """
    snapshot = await session.scalar(
        select(ChatMessageSnapshot).where(
            ChatMessageSnapshot.complaint_id == complaint_id,
            ChatMessageSnapshot.message_id == message_id,
        )
    )
    if snapshot is not None:
        return snapshot
    message = await session.scalar(
        select(ChatMessageHistory).where(ChatMessageHistory.id == message_id)
    )
    if message is None:
        raise ProblemError(NOT_FOUND)
    now = clock.now()
    if (
        message.deleted_at is not None
        and message.deleted_at <= now - settings.chat_message_version_retention
    ):
        # The boundary applies to every capture of a deleted message, not
        # only to the default current-text path.
        raise ProblemError(NOT_FOUND)
    text, captured_version = message.text, message.version
    if version is not None:
        revision = await session.scalar(
            select(ChatMessageVersion).where(
                ChatMessageVersion.message_id == message_id,
                ChatMessageVersion.chat_id == message.chat_id,
                ChatMessageVersion.version == version,
                ChatMessageVersion.purge_at > now,
            )
        )
        if revision is not None:
            text, captured_version = revision.text, revision.version
        elif version != message.version or message.deleted_at is not None:
            # A visible current revision has no hidden row; a deleted
            # message always has a deletion revision until it expires.
            raise ProblemError(NOT_FOUND)
    elif message.deleted_at is not None:
        # A complaint filed after deletion must capture the hidden deletion
        # revision, not the placeholder left in the base row.
        hidden = await session.scalar(
            select(ChatMessageVersion)
            .where(
                ChatMessageVersion.message_id == message_id,
                ChatMessageVersion.purge_at > now,
            )
            .order_by(ChatMessageVersion.version.desc())
            .limit(1)
        )
        if hidden is None:
            raise ProblemError(NOT_FOUND)
        text, captured_version = hidden.text, hidden.version
    snapshot = ChatMessageSnapshot(
        complaint_id=complaint_id,
        chat_id=message.chat_id,
        message_id=message.id,
        sender_id=message.sender_id,
        sequence=message.sequence,
        text=text,
        version=captured_version,
        message_created_at=message.created_at,
        captured_at=now,
    )
    session.add(snapshot)
    await session.flush()
    photos = await message_photos(
        session, message_id, for_evidence=True, for_share=True
    )
    for position, file in enumerate(photos):
        session.add(
            ChatMessageSnapshotPhoto(
                snapshot_id=snapshot.id,
                file_id=file.id,
                key=file.key,
                size=file.size,
                position=position,
            )
        )
    await session.flush()
    return snapshot


async def snapshot_photos(
    session: AsyncSession, snapshot_id: UUID
) -> list[ChatMessageSnapshotPhoto]:
    """Processed photo objects copied into one complaint attachment."""
    return list(
        await session.scalars(
            select(ChatMessageSnapshotPhoto)
            .where(ChatMessageSnapshotPhoto.snapshot_id == snapshot_id)
            .order_by(ChatMessageSnapshotPhoto.position, ChatMessageSnapshotPhoto.id)
        )
    )
