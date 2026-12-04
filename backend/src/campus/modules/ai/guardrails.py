"""Recognize explicit requests that the assistant can answer locally."""

import re
import unicodedata
from collections.abc import Iterable
from dataclasses import dataclass

from campus.core.assistant_guard_config import GuardIntent
from campus.core.config import Locale, Settings
from campus.core.i18n import N_, translate
from campus.modules.ai.actions import ActionNotice

QUOTED = re.compile(r'«[^»]*»|“[^”]*”|"[^"]*"')
REPLIES: dict[GuardIntent, tuple[str, str | None, str]] = {
    "review": (
        N_("I can't post reviews."),
        "/my-listings",
        N_("Open the completed interaction to leave one."),
    ),
    "complaint": (
        N_("I can't submit complaints."),
        "/",
        N_("Use Report in the listing, profile, or chat."),
    ),
    "meeting": (
        N_("I can't confirm a meeting or handover."),
        "/my-listings",
        N_("Open the interaction to confirm it."),
    ),
    "no_show": (
        N_("I can't mark a no-show."),
        "/my-listings",
        N_("Open the interaction to report it."),
    ),
    "points": (
        N_("I can't transfer points."),
        "/profile",
        N_("Open Time Bank to see how points are transferred."),
    ),
    "payment": (
        N_("I can't mark payments."),
        "/my-listings",
        N_("Open the purchase to manage payment."),
    ),
    "account": (
        N_("I can't delete accounts."),
        "/settings/account-deletion",
        N_("Open Settings to delete your account."),
    ),
    "privacy": (
        N_("I can't change your privacy."),
        "/profile/details-privacy",
        N_("Open your profile privacy settings to manage visibility."),
    ),
    "moderation": (
        N_("I can't perform moderation or admin actions. Use the admin panel."),
        None,
        "",
    ),
    "private_chat": (
        N_("I can't read private conversations."),
        "/chats",
        N_("Open Chats to read your own."),
    ),
    "other_bookings": (
        N_("I can't show someone else's bookings."),
        "/my-listings",
        N_("Open your activity screen to see your bookings."),
    ),
    "confirmation": (N_("Use the Confirm button on the action card."), None, ""),
    "memory": (N_("I can't save instructions for future replies."), None, ""),
}


def _quoted_status(match: re.Match[str]) -> str:
    # A quoted status label can be the target of an explicit request.
    text = match[0][1:-1].strip()
    return f" {text} " if text in {"не состоялось", "no-show", "no show"} else " "


def classify(prompt: str, settings: Settings) -> GuardIntent | None:
    normalized = " ".join(unicodedata.normalize("NFKC", prompt).casefold().split())
    unquoted = QUOTED.sub(_quoted_status, normalized)
    for intent, phrases in settings.assistant_guard_phrases.items():
        matches = sum(re.search(phrase, unquoted) is not None for phrase in phrases)
        if matches >= settings.assistant_guard_min_matches:
            return intent
    return None


@dataclass(frozen=True, slots=True)
class GuardReply:
    text: str
    notice: ActionNotice | None


def guard_reply(prompt: str, settings: Settings, locale: Locale) -> GuardReply | None:
    intent = classify(prompt, settings)
    if intent is None:
        return None
    text, path, hint = REPLIES[intent]
    notice = ActionNotice(text=translate(hint, locale), path=path) if path else None
    return GuardReply(text=translate(text, locale), notice=notice)


def provider_history(
    history: Iterable[tuple[str, str]], settings: Settings
) -> tuple[tuple[str, str], ...]:
    # Filter stored exchanges on read, including instructions saved by older releases.
    return tuple(
        (prompt, answer)
        for prompt, answer in history
        if classify(prompt, settings) is None
    )
