"""Canonical quote spans exclude hidden or ambiguous rendered content."""

from uuid import uuid4

import pytest
from pydantic import ValidationError

from campus.modules.ai.quote_projection import (
    QuoteLocator,
    QuoteScope,
    quote_fragments,
    resolve_quote,
)


def test_canonical_passages_bind_to_owner_thread_turn_and_scalar_span() -> None:
    key = b"private-quote-fixture"
    scope = QuoteScope(uuid4(), uuid4(), uuid4())
    answer = "Plain **содержание 🧪**.\n\n[Label](https://private.invalid/file)"
    first, second = quote_fragments(answer, scope, key)
    assert first.text == "Plain содержание 🧪."
    assert second.text == "Label"
    locator = QuoteLocator(
        version="v1",
        turn_id=scope.turn_id,
        ordinal=first.ordinal,
        start=first.text.index("🧪"),
        end=first.text.index("🧪") + 1,
        digest=first.digest,
    )
    assert resolve_quote(answer, scope, key, locator) == "🧪"
    assert (
        resolve_quote(answer.replace("Plain", "Changed"), scope, key, locator) is None
    )
    assert (
        resolve_quote(
            answer,
            QuoteScope(uuid4(), scope.conversation_id, scope.turn_id),
            key,
            locator,
        )
        is None
    )
    assert (
        resolve_quote(
            answer, QuoteScope(scope.owner_id, uuid4(), scope.turn_id), key, locator
        )
        is None
    )
    assert (
        resolve_quote(
            answer,
            QuoteScope(scope.owner_id, scope.conversation_id, uuid4()),
            key,
            locator,
        )
        is None
    )


@pytest.mark.parametrize(
    "source",
    [
        "Before $x$ after.",
        "- [x] Ship release",
        "- [ ] Check exact source",
        "1. [X] Already complete",
        "Before\n\n$$x\n\ny$$\n\nAfter.",
        "<span>hidden</span>",
        "![alt text](https://hidden.invalid/file)",
        "`literal code`",
        "https://hidden.invalid/file",
        "Control \u202e text",
        " " * 64_001,
    ],
)
def test_ambiguous_fragments_are_not_selectable(source: str) -> None:
    assert not quote_fragments(
        source, QuoteScope(uuid4(), uuid4(), uuid4()), b"fixture"
    )


def test_quote_locator_rejects_unbounded_or_raw_payloads() -> None:
    payload = {"version": "v1", "turn_id": uuid4(), "ordinal": 0, "digest": "1" * 64}
    with pytest.raises(ValidationError):
        QuoteLocator.model_validate(payload | {"start": 0, "end": 401})
    with pytest.raises(ValidationError):
        QuoteLocator.model_validate(payload | {"start": 0, "end": 1, "text": "raw"})
