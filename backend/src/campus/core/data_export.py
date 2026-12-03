"""Schema and registration for the module-owned sections of a user archive."""

import re
from collections.abc import Awaitable, Callable
from typing import Any, Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, create_model
from sqlalchemy.ext.asyncio import AsyncSession
from typing_extensions import TypeForm

from campus.core import clock
from campus.core.web import Instant

EXPORT_ROUTES = frozenset(
    {"export_my_data", "list_my_data_exports", "download_my_data_export"}
)

type SectionLoader = Callable[[AsyncSession, UUID], Awaitable[Any]]
_sections: dict[str, tuple[TypeForm[Any], SectionLoader]] = {}

# Free-text fields (including a user's own posts) may mention other addresses.
_EMAIL = re.compile(r"[\w.!#$%&'*+/=?^`{|}~-]+@[\w-]+(?:\.[\w-]+)*", re.UNICODE)


class ArchiveHeader(BaseModel):
    model_config = ConfigDict(extra="forbid")
    schema_version: Literal[1]
    generated_at: Instant


def register_export_section(
    name: str, annotation: TypeForm[Any]
) -> Callable[[SectionLoader], SectionLoader]:
    def register(loader: SectionLoader) -> SectionLoader:
        if name in _sections or name in ArchiveHeader.model_fields:
            raise ValueError(f"Duplicate export section: {name}")
        _sections[name] = (annotation, loader)
        return loader

    return register


def archive_model() -> type[BaseModel]:
    fields: dict[str, Any] = {
        name: (annotation, ...) for name, (annotation, _) in sorted(_sections.items())
    }
    return create_model("UserDataArchive", __base__=ArchiveHeader, **fields)


def redact_addresses(value: Any, allowed: set[str]) -> Any:
    if isinstance(value, str):
        return _EMAIL.sub(
            lambda match: match[0] if match[0].casefold() in allowed else "[redacted]",
            value,
        )
    if isinstance(value, list):
        return [redact_addresses(item, allowed) for item in value]
    if isinstance(value, dict):
        return {key: redact_addresses(item, allowed) for key, item in value.items()}
    return value


async def build_archive(
    session: AsyncSession, user_id: UUID, addresses: set[str]
) -> bytes:
    model = archive_model()
    fields = {
        name: await loader(session, user_id) for name, (_, loader) in _sections.items()
    }
    archive = model.model_validate(
        {"schema_version": 1, "generated_at": clock.now(), **fields}
    )
    redacted = redact_addresses(archive.model_dump(mode="json"), addresses)
    return model.model_validate(redacted).model_dump_json().encode()
