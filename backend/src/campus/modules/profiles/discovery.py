"""Search visible teachers by the bilingual tags they can teach."""

from typing import Any
from uuid import UUID

from sqlalchemy import Select, false, func, literal_column, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Locale
from campus.core.search import bilingual_terms, bilingual_vector
from campus.modules.identity import SkillKind, SkillTag, User, UserSkill
from campus.modules.listings import shared_interaction_exists
from campus.modules.profiles.skill_embeddings import SkillEmbedding, current_embedding
from campus.modules.profiles.skill_matches import visible_skill_people
from campus.modules.university import AccountType


async def skill_search(
    session: AsyncSession, user_id: UUID, q: str, model: str, locale: Locale
) -> Select[Any]:
    viewer = await session.get_one(User, user_id)
    terms = bilingual_terms(q)
    vector = bilingual_vector(SkillTag.name_ru + " " + SkillTag.name_en)
    # Direct discovery uses the profile's privacy audience. Suggestions have
    # their own reciprocal matching and dismissal rules.
    student_audience = (
        User.area_privacy == "students"
        if viewer.account_type == AccountType.STUDENT
        else false()
    )
    audience = or_(student_audience, shared_interaction_exists(viewer.id, User.id))
    return (
        select(
            User.id,
            SkillTag.id.label("match_id"),
            func.concat_ws(" ", User.first_name, User.last_name).label("title"),
            SkillTag.name_column(locale).label("snippet"),
            literal_column("NULL::uuid").label("topic_id"),
            vector.bool_op("@@")(terms).label("lexical"),
            func.ts_rank_cd(vector, terms).label("rank"),
            SkillEmbedding.embedding,
            SkillEmbedding.dimensions,
            SkillEmbedding.indexed_at,
        )
        .join(UserSkill, UserSkill.user_id == User.id)
        .join(SkillTag, SkillTag.id == UserSkill.tag_id)
        .outerjoin(SkillEmbedding, current_embedding(model))
        .where(UserSkill.kind == SkillKind.CAN, visible_skill_people(viewer), audience)
    )
