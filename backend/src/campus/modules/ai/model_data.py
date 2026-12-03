"""Serialize untrusted content before it crosses the assistant model boundary."""

import json

_MARKUP_ESCAPES = str.maketrans(
    {character: f"\\u{ord(character):04x}" for character in "<>&`"}
)


def data_block(field: str, value: object) -> str:
    """Use JSON escapes so payloads cannot introduce literal markup delimiters."""
    return json.dumps(
        {field: value}, ensure_ascii=False, separators=(",", ":")
    ).translate(_MARKUP_ESCAPES)
