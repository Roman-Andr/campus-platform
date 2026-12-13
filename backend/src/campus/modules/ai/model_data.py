"""Serialize untrusted content before it crosses the assistant model boundary."""

import json

_MARKUP_ESCAPES = str.maketrans(
    {character: f"\\u{ord(character):04x}" for character in "<>&`"}
)


def data_block(field: str, value: object) -> str:
    """Use JSON escapes so payloads cannot introduce literal markup delimiters."""
    return data_envelope({field: value})


def data_envelope(fields: dict[str, object]) -> str:
    return json.dumps(fields, ensure_ascii=False, separators=(",", ":")).translate(
        _MARKUP_ESCAPES
    )
