"""Bounded bulk inserts for the standalone synthetic snapshot writer."""

from collections import defaultdict
from typing import Any, cast

from sqlalchemy import Table, insert
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.sql.ddl import sort_tables

from campus.core.db import Base


class Rows:
    def __init__(self) -> None:
        self.pending: dict[type[Base], list[dict[str, Any]]] = defaultdict(list)

    def add(self, model: type[Base], **values: Any) -> None:
        self.pending[model].append(values)

    async def flush(self, session: AsyncSession) -> None:
        models = {cast(Table, model.__table__): model for model in self.pending}
        for table in sort_tables(models):
            model = models[table]
            await session.execute(
                insert(model),
                self.pending[model],
                execution_options={"render_nulls": True},
            )
        self.pending.clear()
