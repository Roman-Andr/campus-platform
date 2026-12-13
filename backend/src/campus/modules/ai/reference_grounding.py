"""Validate reference answers and build internal links from trusted source IDs."""

import re
import string
from dataclasses import dataclass
from typing import Any, Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict

from campus.core.config import Locale
from campus.core.i18n import N_, translate

REFERENCE_READ = "search_official_reference"
_MISSING = N_("I couldn't verify an answer in the current official Campus reference.")
_CONFLICT = N_(
    "The official Campus sources disagree. Check the excerpts before relying on them."
)
_SOURCE = N_("Official reference excerpt {number}")
_MIN_CONFLICT_SOURCES = 2
_EXPLICIT_REFERENCE = re.compile(
    r"^ *(?:справка|справочник кампуса|campus reference|campus help) *:",
    re.IGNORECASE,
)
_CAMPUS_PLACE = re.compile(r"\b(?:библиотек\w*|столов\w*|library|cafeteria)\b")
_CAMPUS_FACT = re.compile(
    r"^(?:(?:please|пожалуйста)[,:]? )?"
    r"(?:до скольки|часы работы|когда закрывается|когда открывается|"
    r"где находится|как пройти|what time|opening hours|closing hours|"
    r"when does|where is)\b"
)
_MARKDOWN_PUNCTUATION = str.maketrans(
    {character: f"\\{character}" for character in string.punctuation}
)


def uses_official_reference(prompt: str) -> bool:
    """Choose the mode from the current user's own request, never evidence."""
    text = " ".join(prompt.casefold().split())
    return bool(
        _EXPLICIT_REFERENCE.match(text)
        or (_CAMPUS_PLACE.search(text) and _CAMPUS_FACT.search(text))
    )


def _inert_excerpt(text: str) -> str:
    # Also escape URL punctuation and line-leading Markdown; only the UI's
    # separate, UUID-owned reference cards may offer clickable links.
    return "\n".join(
        f"> {line}" for line in text.translate(_MARKDOWN_PUNCTUATION).splitlines()
    )


@dataclass(frozen=True, slots=True)
class ReferenceExcerpt:
    id: UUID
    document_id: UUID
    text: str


class _Selection(BaseModel):
    model_config = ConfigDict(strict=True, extra="forbid")

    status: Literal["answer", "insufficient", "conflict"]
    sources: list[int]


def _note(source: ReferenceExcerpt, number: int, locale: Locale) -> tuple[str, str]:
    return translate(
        _SOURCE, locale, number=number
    ), f"/campus-reference/fragments/{source.id}"


@dataclass(frozen=True, slots=True)
class ReferenceTargets:
    """Only the fragment IDs retained in the bounded, masked tool output."""

    ids: tuple[UUID, ...]

    @classmethod
    def from_retained(cls, retained: dict[str, Any]) -> ReferenceTargets:
        return cls(
            tuple(
                UUID(item["id"])
                for item in retained.get("items", [])
                if item["source"] == "official" and item.get("topic_id") is None
            )
        )

    def resolve(self, current: dict[UUID, tuple[UUID, str]]) -> ReferenceEvidence:
        if set(self.ids) != current.keys():
            return ReferenceEvidence(())
        # Preserve model numbering. Escape original text, never provider aliases.
        return ReferenceEvidence(
            tuple(ReferenceExcerpt(key, *current[key]) for key in self.ids)
        )


@dataclass(frozen=True, slots=True)
class ReferenceEvidence:
    excerpts: tuple[ReferenceExcerpt, ...]

    def answer(self, text: str, locale: Locale) -> tuple[str, list[tuple[str, str]]]:
        try:
            answer, references = self._validated(text)
        except ValueError:
            answer, references = _MISSING, range(len(self.excerpts))
        return translate(answer, locale) if answer in {
            _MISSING,
            _CONFLICT,
        } else answer, [
            _note(self.excerpts[index], index + 1, locale) for index in references
        ]

    def _validated(self, text: str) -> tuple[str, list[int] | range]:
        selection = _Selection.model_validate_json(text)
        if selection.status == "insufficient":
            if selection.sources:
                raise ValueError
            return _MISSING, range(len(self.excerpts))
        indices = [number - 1 for number in selection.sources]
        if len(set(indices)) != len(indices) or any(
            not 0 <= index < len(self.excerpts) for index in indices
        ):
            raise ValueError
        if selection.status == "conflict":
            documents = {self.excerpts[index].document_id for index in indices}
            if len(documents) < _MIN_CONFLICT_SOURCES:
                raise ValueError
            return _CONFLICT, indices
        if not indices:
            raise ValueError
        # The model selects whole predefined units, not a substring. This
        # preserves qualifications and negation present in the chosen unit.
        return "\n\n".join(
            _inert_excerpt(self.excerpts[index].text) for index in indices
        ), indices
