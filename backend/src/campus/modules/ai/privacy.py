"""Replace identifying text using a mapping local to a single gateway call."""

import re
from collections.abc import Iterable
from unicodedata import normalize

from sqlalchemy import func, literal_column, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.modules.identity import User

_LABEL = re.compile(r"\[[PELTH]\d+\]")
_LINK = r"(?:(?:[a-z][a-z0-9+.-]*:)?//[^\s<>()\"'\[\]]*?)?"
_URL_TAIL = r"[^\s<>()\"'\[\]]*"
_UUID = r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}"
_PROFILE = rf"(?<!\w){_LINK}/(?:users|profiles?)/{_UUID}\b{_URL_TAIL}|campus://users/{_UUID}\b{_URL_TAIL}"
_TELEGRAM = (
    rf"(?<![\w@.])(?:https?://)?(?:www\.)?(?:t\.me|telegram\.me)/{_URL_TAIL}"
    rf"|tg://{_URL_TAIL}|(?<![\w@])@[a-z0-9_]+\b"
)
_EMAIL = r"(?<![\w@])(?:mailto:)?[\w.!#$%&'*+/=?^{}|~\x60-]+@[\w-]+(?:\.[\w-]+)+"
_PHONE = (
    r"(?<!\w)\+?\(?\d(?:[ \t().\-\u00a0\u202f]*\d){6,14}(?!\d)"
    r"(?:[ \t]*(?:ext\.?|x|доб\.?|#)[ \t]*\d+)?"
)
_CONTACTS = rf"(?P<L>{_PROFILE})|(?P<E>{_EMAIL})|(?P<T>{_TELEGRAM})|(?P<H>{_PHONE})"


class Pseudonyms:
    def __init__(self, names: Iterable[str], inputs: Iterable[str]) -> None:
        self._originals: dict[str, str] = {}
        self._labels: dict[tuple[str, str], str] = {}
        self._used: set[str] = set()
        self._next: dict[str, int] = {}
        self._names: set[str] = set()
        self.extend(names, inputs)

    def extend(self, names: Iterable[str], inputs: Iterable[str]) -> None:
        self._used.update(label for value in inputs for label in _LABEL.findall(value))
        self._names.update(set(names) - {""})
        spellings = sorted(self._names, key=lambda name: (-len(name), name))
        people = r"|(?<!\w)(?P<P>" + "|".join(map(re.escape, spellings)) + r")(?!\w)"
        self._pattern = re.compile(_CONTACTS + (people if spellings else ""), re.I)

    def mask(self, value: str) -> str:
        def replace(match: re.Match[str]) -> str:
            kind = match.lastgroup
            assert kind is not None  # noqa: S101 - every alternative is named
            original = match[0]
            # Leave sentence punctuation outside of a URL placeholder.
            contact = original.rstrip(".,!?;:") if kind in {"L", "T"} else original
            key = (kind, contact)
            if key not in self._labels:
                index = self._next.get(kind, 1)
                while (label := f"[{kind}{index}]") in self._used:
                    index += 1
                self._next[kind] = index + 1
                self._labels[key] = label
                self._originals[label] = contact
            return self._labels[key] + original[len(contact) :]

        return self._pattern.sub(replace, value)

    def person_names(self) -> dict[str, str]:
        return {
            label: name
            for label, name in self._originals.items()
            if label.startswith("[P")
        }

    def restore_fragment(self, value: str) -> tuple[str, str]:
        """Hold a trailing partial alias until its next streamed fragment."""
        start = value.rfind("[")
        if start >= 0:
            tail = value[start:]
            if any(
                label != tail and label.startswith(tail) for label in self._originals
            ):
                return self.restore(value[:start]), tail
        return self.restore(value), ""

    def restore(self, value: str) -> str:
        return _LABEL.sub(lambda match: self._originals.get(match[0], match[0]), value)


async def pseudonymize(
    session: AsyncSession,
    inputs: tuple[str, ...],
    *,
    aliases: Pseudonyms | None = None,
    names: Iterable[str] = (),
) -> tuple[tuple[str, ...], Pseudonyms]:
    inputs = tuple(normalize("NFKC", value) for value in inputs)
    # Read only account names that occur in the source text. Names are also
    # replaced when the caller supplies plain text without participant IDs.
    source = "\n".join(inputs).lower()
    first = func.normalize(User.first_name, literal_column("NFKC"))
    last = func.normalize(User.last_name, literal_column("NFKC"))
    rows = await session.execute(
        select(User.first_name, User.last_name).where(
            User.anonymized_at.is_(None),
            or_(
                func.strpos(source, func.lower(first)) > 0,
                func.strpos(source, func.lower(last)) > 0,
            ),
        )
    )
    spellings = {normalize("NFKC", name).strip() for name in names}
    for first_name, last_name in rows:
        given, surname = (
            normalize("NFKC", name).strip() for name in (first_name, last_name)
        )
        spellings.update((given, surname, f"{given} {surname}", f"{surname} {given}"))
    if aliases is None:
        aliases = Pseudonyms(spellings, inputs)
    else:
        aliases.extend(spellings, inputs)
    return tuple(aliases.mask(value) for value in inputs), aliases
