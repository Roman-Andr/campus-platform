"""Identity-owned fields for a user's data export."""

from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.data_export import register_export_section
from campus.core.web import Instant
from campus.modules.identity.consents import ConsentDecision, DocumentVersion
from campus.modules.identity.models import (
    HiddenSkillMatch,
    TelegramLink,
    User,
    UserEmail,
    UserSkill,
)


class AddressRecord(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    email: str
    kind: str
    verified_at: Instant | None


class SkillRecord(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    kind: str
    tag_id: UUID


class ProfileRecord(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    id: UUID
    first_name: str
    last_name: str
    account_type: str
    city_id: UUID | None
    dormitory_id: UUID | None
    faculty_id: UUID | None
    course: int | None
    message_policy: str
    area_privacy: str
    created_at: Instant


class TelegramLinkRecord(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    telegram_user_id: int
    mini_app_linked: bool = True
    bot_chat_id: int | None = None
    bot_linked_at: Instant | None = None
    linked_at: Instant


class ProfileSection(ProfileRecord):
    addresses: list[AddressRecord]
    skills: list[SkillRecord]
    hidden_skill_match_ids: list[UUID] = Field(default_factory=list)
    telegram_link: TelegramLinkRecord | None = None


class ConsentRecord(BaseModel):
    model_config = ConfigDict(from_attributes=True)
    document_id: UUID
    kind: str
    version: int
    accepted: bool
    decided_at: Instant


async def export_addresses(session: AsyncSession, user: User) -> list[AddressRecord]:
    rows = await session.scalars(
        select(UserEmail).where(UserEmail.user_id == user.id).order_by(UserEmail.id)
    )
    addresses = [AddressRecord.model_validate(row) for row in rows]
    if all(row.email != user.email for row in addresses):
        addresses.insert(
            0, AddressRecord(email=user.email, kind="primary", verified_at=None)
        )
    return addresses


@register_export_section("profile", ProfileSection)
async def export_profile(session: AsyncSession, user_id: UUID) -> ProfileSection:
    user = (await session.scalars(select(User).where(User.id == user_id))).one()
    skills = await session.scalars(
        select(UserSkill)
        .where(UserSkill.user_id == user_id)
        .order_by(UserSkill.kind, UserSkill.tag_id)
    )
    hidden_matches = await session.scalars(
        select(HiddenSkillMatch.match_id)
        .where(HiddenSkillMatch.user_id == user_id)
        .order_by(HiddenSkillMatch.match_id)
    )
    telegram = await session.get(TelegramLink, user_id)
    return ProfileSection(
        **ProfileRecord.model_validate(user).model_dump(),
        addresses=await export_addresses(session, user),
        telegram_link=TelegramLinkRecord.model_validate(telegram) if telegram else None,
        skills=[SkillRecord.model_validate(row) for row in skills],
        hidden_skill_match_ids=list(hidden_matches),
    )


@register_export_section("consents", list[ConsentRecord])
async def export_consents(session: AsyncSession, user_id: UUID) -> list[ConsentRecord]:
    rows = await session.execute(
        select(
            ConsentDecision.document_id,
            DocumentVersion.kind,
            DocumentVersion.version,
            ConsentDecision.accepted,
            ConsentDecision.decided_at,
        )
        .join(DocumentVersion, DocumentVersion.id == ConsentDecision.document_id)
        .where(ConsentDecision.user_id == user_id)
        .order_by(ConsentDecision.decided_at, ConsentDecision.id)
    )
    return [ConsentRecord.model_validate(row) for row in rows]
