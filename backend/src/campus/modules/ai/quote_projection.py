"""Bounded canonical text for private quotes, independent of rendered offsets."""

import hmac
import json
import re
from collections.abc import Iterator
from dataclasses import dataclass
from typing import Annotated, Literal
from unicodedata import category, normalize
from uuid import UUID

from markdown_it import MarkdownIt
from markdown_it.token import Token
from pydantic import BaseModel, ConfigDict, Field, StringConstraints, model_validator

_MAX_SOURCE = 64_000
_MAX_FRAGMENTS = 48
_MAX_FRAGMENT = 2_048
_MAX_QUOTE = 400
_VISIBLE_STYLING = frozenset(
    ("em_open", "em_close", "strong_open", "strong_close", "s_open", "s_close")
)
_LINK_LIKE = re.compile(
    r"\b(?:[a-z][a-z0-9+.-]*://|(?:mailto|tel|data|javascript|file|content|blob):|www\.)",
    re.I,
)
_TASK_MARKER = re.compile(r"^\s*\[[ xX]\](?:\s|$)")
_MARKDOWN = MarkdownIt("commonmark").enable(["table", "strikethrough"])


@dataclass(frozen=True, slots=True)
class QuoteScope:
    owner_id: UUID
    conversation_id: UUID
    turn_id: UUID


@dataclass(frozen=True, slots=True)
class QuoteFragment:
    ordinal: int
    text: str
    digest: str


class QuoteLocator(BaseModel):
    """A half-open Unicode scalar span in a server-issued fragment."""

    model_config = ConfigDict(extra="forbid")
    version: Literal["v1"]
    turn_id: UUID
    ordinal: Annotated[int, Field(ge=0, lt=_MAX_FRAGMENTS, strict=True)]
    start: Annotated[int, Field(ge=0, lt=_MAX_FRAGMENT, strict=True)]
    end: Annotated[int, Field(gt=0, le=_MAX_FRAGMENT, strict=True)]
    digest: Annotated[
        str, StringConstraints(min_length=64, max_length=64, pattern=r"^[0-9a-f]{64}$")
    ]

    @model_validator(mode="after")
    def validate_span(self) -> QuoteLocator:
        if not 0 < self.end - self.start <= _MAX_QUOTE:
            raise ValueError("Invalid quote span")
        return self


def _normalize(text: str) -> str | None:
    if any(category(char).startswith("C") and char not in "\t\r\n" for char in text):
        return None
    cleaned = " ".join(normalize("NFC", text).split())
    if not 0 < len(cleaned) <= _MAX_FRAGMENT or _LINK_LIKE.search(cleaned):
        return None
    return cleaned


def _inline_pieces(token: Token) -> Iterator[str]:
    children = token.children or ()
    if (
        "$" in token.content
        or _TASK_MARKER.match(token.content)
        or any(child.type == "html_inline" for child in children)
    ):
        # Flutter may render a task marker as a checkbox, not visible text.
        return
    text: list[str] = []
    for child in children:
        if child.type == "text":
            text.append(child.content)
        elif child.type in {"softbreak", "hardbreak"}:
            text.append(" ")
        elif child.type not in _VISIBLE_STYLING:
            # Link targets, images, literal code and unknown widgets are not copied.
            yield "".join(text)
            text.clear()
    yield "".join(text)


def _pieces(answer: str) -> Iterator[str]:
    for token in _MARKDOWN.parse(answer):
        if token.type == "inline":
            yield from _inline_pieces(token)


def _digest(key: bytes, scope: QuoteScope, ordinal: int, text: str) -> str:
    payload = json.dumps(
        [
            "campus-visible-quote-v1",
            str(scope.owner_id),
            str(scope.conversation_id),
            str(scope.turn_id),
            ordinal,
            text,
        ],
        ensure_ascii=False,
        separators=(",", ":"),
    ).encode("utf-8")
    return hmac.digest(key, payload, "sha256").hex()


def quote_fragments(answer: str, scope: QuoteScope, key: bytes) -> list[QuoteFragment]:
    # Display math may cross Markdown block boundaries in Flutter.
    if not answer or len(answer) > _MAX_SOURCE or "$$" in answer:
        return []
    result: list[QuoteFragment] = []
    for raw in _pieces(answer):
        if (text := _normalize(raw)) is not None:
            ordinal = len(result)
            result.append(
                QuoteFragment(ordinal, text, _digest(key, scope, ordinal, text))
            )
            if len(result) == _MAX_FRAGMENTS:
                break
    return result


def resolve_quote(
    answer: str, scope: QuoteScope, key: bytes, locator: QuoteLocator
) -> str | None:
    if locator.turn_id != scope.turn_id:
        return None
    fragments = quote_fragments(answer, scope, key)
    if locator.ordinal >= len(fragments):
        return None
    fragment = fragments[locator.ordinal]
    if not hmac.compare_digest(fragment.digest, locator.digest) or locator.end > len(
        fragment.text
    ):
        return None
    selection = fragment.text[locator.start : locator.end]
    return selection if selection.strip() else None
