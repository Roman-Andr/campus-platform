"""Personal and group chats with reliable, ordered and deduplicated delivery.

Public interface of the module. Other modules import only this package,
never its submodules (enforced by import-linter).
"""

# Importing registers the outbox handler that publishes committed messages
# and the cleanup jobs for archived messages and empty chats.
from campus.modules.chat import consumers as _consumers  # noqa: F401
from campus.modules.chat import export as _export  # noqa: F401
from campus.modules.chat import retention as _retention  # noqa: F401
from campus.modules.chat.api import router
from campus.modules.chat.groups import (
    SUMMARY_UNAVAILABLE,
    require_group,
    sync_group_chat,
)
from campus.modules.chat.models import (
    GROUP_CHAT_KINDS,
    GROUP_CHATS,
    PERSONAL_KIND,
    Chat,
    ChatMember,
    ChatMessage,
    ChatMessageArchive,
    ChatMessageDedup,
    ChatMessageHistory,
    ChatMessageSnapshot,
    ChatMessageSnapshotPhoto,
    ChatMessageVersion,
    ChatReadState,
)
from campus.modules.chat.presence import chat_is_open
from campus.modules.chat.retention import purge_message_versions
from campus.modules.chat.service import (
    MESSAGE_TOPIC,
    PRESENCE_TOPIC,
    READ_TOPIC,
    body_fingerprint,
    chat_read_states,
    check_link,
    content_hash,
    create_personal_chat,
    delete_message,
    edit_message,
    leave_chat,
    mark_chat_read,
    message_evidence,
    post_message,
    readable_message,
    require_membership,
    snapshot_message,
    snapshot_photos,
    unread_messages,
)

__all__ = [
    "GROUP_CHATS",
    "GROUP_CHAT_KINDS",
    "MESSAGE_TOPIC",
    "PERSONAL_KIND",
    "PRESENCE_TOPIC",
    "READ_TOPIC",
    "SUMMARY_UNAVAILABLE",
    "Chat",
    "ChatMember",
    "ChatMessage",
    "ChatMessageArchive",
    "ChatMessageDedup",
    "ChatMessageHistory",
    "ChatMessageSnapshot",
    "ChatMessageSnapshotPhoto",
    "ChatMessageVersion",
    "ChatReadState",
    "body_fingerprint",
    "chat_is_open",
    "chat_read_states",
    "check_link",
    "content_hash",
    "create_personal_chat",
    "delete_message",
    "edit_message",
    "leave_chat",
    "mark_chat_read",
    "message_evidence",
    "post_message",
    "purge_message_versions",
    "readable_message",
    "require_group",
    "require_membership",
    "router",
    "snapshot_message",
    "snapshot_photos",
    "sync_group_chat",
    "unread_messages",
]
