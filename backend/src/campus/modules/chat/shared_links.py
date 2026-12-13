"""Bounded, display-only HTTP URL projection for ordinary chat shared search."""

import re
from unicodedata import category
from urllib.parse import urlsplit

# Do not parse a URL glued to text/another scheme. This finds full text
# literals only, not Markdown-synthesized destinations, embeds or redirects.
_HTTP_LITERAL = re.compile(r"(?<![\w:/])https?://[^\s<>\x00-\x1f\x7f]+", re.IGNORECASE)
_TRAILING_PUNCTUATION = ".,;!?)]}»\u201d\u2019"
MAX_CANDIDATE_URL_CHARS = 2_048
MAX_LINKS_PER_MESSAGE = 8


def display_chat_links(text: str, query: str = "") -> tuple[str, ...]:
    """Return up to eight distinct inert labels; the origin is the only action.

    The label omits query/fragment data. Reject userinfo rather than
    suggesting that the sanitized label is the pasted destination.
    """
    labels: dict[str, None] = {}
    needle = query.strip().casefold()
    for match in _HTTP_LITERAL.finditer(text):
        value = match.group().rstrip(_TRAILING_PUNCTUATION)
        if (
            len(value) > MAX_CANDIDATE_URL_CHARS
            or "\\" in value
            or any(category(char) in {"Cc", "Cf"} for char in value)
        ):
            continue
        try:
            parsed = urlsplit(value)
            if not parsed.hostname or parsed.username is not None:
                continue
            # Access the property to reject out-of-range or malformed ports.
            _ = parsed.port
        except ValueError:
            continue
        label = f"{parsed.scheme}://{parsed.netloc}{parsed.path}"
        if needle in label.casefold():
            labels[label] = None
        if len(labels) == MAX_LINKS_PER_MESSAGE:
            break
    return tuple(labels)
