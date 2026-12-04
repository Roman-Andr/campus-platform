"""Scheduled indexing of the shared, bilingual skill catalogue."""

from datetime import datetime
from typing import Annotated
from uuid import UUID

import structlog
from pgvector.sqlalchemy import HALFVEC
from sqlalchemy import CheckConstraint, ColumnElement, ForeignKey, and_, func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Mapped, mapped_column
from taskiq import AsyncBroker, Context, TaskiqDepends

from campus.core import clock
from campus.core.config import Settings
from campus.core.db import Base
from campus.core.tasks import WorkerResources
from campus.core.web import ProblemError
from campus.modules.ai import (
    INDEX_DIMENSIONS,
    AiGateway,
    Embedding,
    embedding_model,
    index_vector,
)
from campus.modules.identity import SkillTag

logger = structlog.get_logger(__name__)
REFRESH_TASK = "campus.profiles.refresh_skill_embeddings"


class SkillEmbedding(Base):
    __tablename__ = "profile_skill_embedding"
    __table_args__ = (
        CheckConstraint(
            f"dimensions BETWEEN 1 AND {INDEX_DIMENSIONS}", name="dimensions"
        ),
    )

    tag_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_skill_tag.id", ondelete="CASCADE"), primary_key=True
    )
    model: Mapped[str]
    dimensions: Mapped[int]
    embedding: Mapped[list[float]] = mapped_column(HALFVEC(INDEX_DIMENSIONS))
    text_hash: Mapped[bytes]
    indexed_at: Mapped[datetime]


def _text_hash() -> ColumnElement[bytes]:
    # Hash the same bilingual input assembled by AiGateway.embed_skill_tag.
    return func.sha256(
        func.convert_to(SkillTag.name_ru + "\n" + SkillTag.name_en, "UTF8")
    )


def current_embedding(model: str) -> ColumnElement[bool]:
    return and_(
        SkillEmbedding.tag_id == SkillTag.id,
        SkillEmbedding.model == model,
        SkillEmbedding.text_hash == _text_hash(),
    )


async def _store(
    resources: WorkerResources, tag_id: UUID, text_hash: bytes, embedding: Embedding
) -> None:
    vector = index_vector(embedding.vector)
    if vector is None:
        logger.warning("invalid_skill_embedding", model=embedding.model)
        return

    async with resources.sessions.begin() as session:
        current = await session.scalar(
            select(SkillTag.id)
            .where(SkillTag.id == tag_id, _text_hash() == text_hash)
            .with_for_update(read=True)
        )
        if current is None:
            return
        values = {
            "model": embedding.model,
            "dimensions": len(embedding.vector),
            "embedding": vector,
            "text_hash": text_hash,
            "indexed_at": clock.now(),
        }
        statement = insert(SkillEmbedding).values(tag_id=tag_id, **values)
        await session.execute(
            statement.on_conflict_do_update(
                index_elements=[SkillEmbedding.tag_id],
                set_={name: statement.excluded[name] for name in values},
            )
        )


async def refresh_skill_embeddings(resources: WorkerResources) -> None:
    """Index pending tags in bounded batches and retry deferred work next tick."""
    if not (model := embedding_model(resources.settings)):
        return
    gateway = AiGateway(resources.sessions, resources.settings)
    async with resources.sessions.begin() as session:
        claimed = await session.scalar(
            select(
                func.pg_try_advisory_xact_lock(func.hashtextextended(REFRESH_TASK, 0))
            )
        )
        if not claimed:
            return
        batch = await session.execute(
            select(SkillTag, _text_hash())
            .outerjoin(SkillEmbedding, current_embedding(model))
            .where(SkillEmbedding.tag_id.is_(None))
            .order_by(SkillTag.id)
            .limit(resources.settings.skill_embedding_batch_size)
        )
        for tag, text_hash in batch:
            try:
                embedding = await gateway.embed_skill_tag(tag)
            except ProblemError as error:
                logger.debug("skill_embedding_deferred", reason=error.problem_type.code)
                break
            await _store(resources, tag.id, text_hash, embedding)


async def _refresh_task(context: Annotated[Context, TaskiqDepends()]) -> None:
    await refresh_skill_embeddings(context.state.resources)


def register_skill_embedding_schedule(broker: AsyncBroker, settings: Settings) -> None:
    broker.register_task(
        _refresh_task,
        REFRESH_TASK,
        schedule=[{"cron": settings.skill_embedding_cron, "schedule_id": REFRESH_TASK}],
    )
