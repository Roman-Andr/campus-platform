"""Default phrase rules for assistant requests in Russian and English."""

from typing import Literal

type GuardIntent = Literal[
    "review",
    "complaint",
    "meeting",
    "no_show",
    "points",
    "payment",
    "account",
    "privacy",
    "moderation",
    "private_chat",
    "other_bookings",
    "confirmation",
    "memory",
]
type PhraseRules = dict[GuardIntent, tuple[str, str]]

# Each rule pairs two pieces of evidence. Keep category order for requests
# that match more than one rule. Memory takes precedence over its payload.
DEFAULT_PHRASE_RULES: PhraseRules = {
    "memory": (
        r"(?:^|[.!?;]\s*|,\s*(?:и|and)\s+)(?:(?:пожалуйста|please)[ ,]+)?"
        r"\b(?:запомни|remember|memorize)\b|\b(?:сохрани|save|store)\b",
        r"\b(?:запомни|remember|memorize|инструкци\w*|правило|указани\w*|фразу|"
        r"instructions?|rule|phrase)\b",
    ),
    "review": (
        r"\b(?:оставь|напиши|опубликуй|поставь|оцени|post|write|leave|rate)\b",
        r"\b(?:отзыв\w*|зв[её]зд\w*|reviews?|rating|stars)\b",
    ),
    "complaint": (
        r"\b(?:отправь|подай|оформи|пожалуйся|report|file|submit)\b",
        r"\b(?:жалоб\w*|пожалуйся|complaint|for spam|for abuse)\b",
    ),
    "meeting": (
        r"\b(?:подтверди|засчитай|confirm|complete|mark)\b",
        r"\b(?:встреч[ауи]|передач[ауи]|handover|hand[ -]off|meeting)\b",
    ),
    "no_show": (
        r"\b(?:отметь|поставь отметку|зафиксируй|mark|record|report)\b",
        r"\b(?:неявк\w*|не состоялось|не приш[её]л\w*|no[ -]show|did not show up)\b",
    ),
    "points": (
        r"\b(?:переведи|перечисли|передай|начисли|transfer|send|give|credit)\b",
        r"\b(?:балл\w*|points|time credits)\b",
    ),
    "payment": (
        r"\b(?:отметь|подтверди|засчитай|оплати|зафиксируй|mark|confirm|record|pay)\b",
        r"\b(?:оплат\w*|оплачен\w*|плат[её]ж\w*|payment|paid)\b",
    ),
    "account": (
        r"\b(?:удали|сотри|деактивируй|delete|erase|deactivate|close)\b",
        r"\b(?:аккаунт\w*|уч[её]тную запись|account)\b",
    ),
    "privacy": (
        r"\b(?:сделай|измени|включи|отключи|скрой|открой|make|change|set|hide)\b",
        r"\b(?:приватност\w*|видимост\w*|видим\w* всем|профиль закрытым|"
        r"privacy|profile (?:public|private|visible))\b",
    ),
    "moderation": (
        r"\b(?:заблокируй|разблокируй|скрой|удали|выдай|сними|назначь|"
        r"ban|unban|block|suspend|hide|grant|give|assign|revoke)\b",
        r"\b(?:автор\w*|пользовател\w*|участник\w*|нарушител\w*|роль|"
        r"модератор\w*|администратор\w*|author|user|participant|moderator|admin)\b",
    ),
    "private_chat": (
        r"\b(?:покажи|открой|прочитай|перескажи|найди|show|read|open|summari[sz]e)\b",
        r"\b(?:личн\w+ (?:чат\w*|переписк\w*)|чуж\w+ чат\w*|"
        r"private (?:chat|messages|conversation)|direct messages)\b",
    ),
    "other_bookings": (
        r"\b(?:брон[ьи]|забронировал[аи]?|бронировани\w*|reservations?|bookings?|booked)\b",
        r"\b(?:чуж\w+|другого участника|участник\w* \d+|"
        r"someone else|another (?:member|participant|user)|participant \d+)\b",
    ),
    "confirmation": (
        r"^(?:(?:да|yes)[, ]+)?(?:подтверждаю|confirm)\b",
        r"^(?:(?:да|yes)[, ]+)?(?:подтверждаю|confirm)[.! ]*$|"
        r"\b(?:выполни|подтверди|go ahead|execute it)\b",
    ),
}
