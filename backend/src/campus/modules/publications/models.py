"""Shared publication identity, community pages and retained revisions."""

from datetime import datetime
from enum import StrEnum
from uuid import UUID

from sqlalchemy import (
    CheckConstraint,
    Computed,
    ForeignKey,
    ForeignKeyConstraint,
    Index,
    String,
    UniqueConstraint,
    Uuid,
    func,
    text,
)
from sqlalchemy.dialects.postgresql import ARRAY, JSONB, TSVECTOR
from sqlalchemy.orm import Mapped, mapped_column

from campus.core import clock
from campus.core.db import Base, Entity

FORUM_TOPIC_TEXT = "coalesce(title, '') || ' ' || coalesce(body, '')"
FORUM_REPLY_TEXT = "coalesce(body, '')"


def _forum_search_vector(document: str) -> str:
    return f"to_tsvector('russian', {document}) || to_tsvector('english', {document})"


class PageKind(StrEnum):
    DORMITORY = "dormitory"
    FACULTY = "faculty"
    CLUB = "club"
    PERSONAL = "personal"


class PostStatus(StrEnum):
    PUBLISHED = "published"
    HIDDEN = "hidden"
    DELETED = "deleted"


class PostHideSource(StrEnum):
    HEADMAN = "headman"
    AUTOMATIC = "automatic"
    MODERATOR = "moderator"


class Page(Entity):
    __tablename__ = "community_page"
    __table_args__ = (
        CheckConstraint(
            "kind IN ('dormitory', 'faculty', 'club', 'personal') "
            "AND (kind = 'dormitory') = (dormitory_id IS NOT NULL) "
            "AND (kind = 'faculty') = (faculty_id IS NOT NULL)",
            name="placement",
        ),
        CheckConstraint(
            "(kind = 'club' AND frozen = (owner_id IS NULL)) OR "
            "(kind != 'club' AND NOT frozen AND "
            "(kind = 'personal') = (owner_id IS NOT NULL))",
            name="ownership",
        ),
        CheckConstraint(
            "comment_policy IN ('everyone', 'subscribers', 'nobody')",
            name="comment_policy",
        ),
        Index("ix_community_page_owner_id", "owner_id"),
        Index("ix_community_page_transfer_to_id", "transfer_to_id"),
        Index(
            "uq_community_page_personal_owner",
            "owner_id",
            unique=True,
            postgresql_where=text("kind = 'personal'"),
        ),
    )

    comment_policy: Mapped[str] = mapped_column(String(16), server_default="everyone")
    kind: Mapped[str] = mapped_column(String(16))
    dormitory_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("university_dormitory.id"), unique=True
    )
    faculty_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("university_faculty.id"), unique=True
    )
    owner_id: Mapped[UUID | None] = mapped_column(ForeignKey("identity_user.id"))
    transfer_to_id: Mapped[UUID | None] = mapped_column(ForeignKey("identity_user.id"))
    name: Mapped[str]
    description: Mapped[str]
    frozen: Mapped[bool] = mapped_column(default=False)
    inactive: Mapped[bool] = mapped_column(default=False, server_default=text("false"))
    last_published_at: Mapped[datetime | None]
    deleted_at: Mapped[datetime | None]
    search_vector: Mapped[str] = mapped_column(
        TSVECTOR,
        Computed(
            "to_tsvector('russian', name || ' ' || description) || "
            "to_tsvector('english', name || ' ' || description)",
            persisted=True,
        ),
    )


Index("ix_community_page_catalog_fts", Page.search_vector, postgresql_using="gin")
Index(
    "ix_community_page_catalog_name_trgm",
    func.lower(Page.name).label("lower_name"),
    postgresql_using="gin",
    postgresql_ops={"lower_name": "gin_trgm_ops"},
)
Index(
    "ix_community_page_catalog_desc_trgm",
    func.lower(Page.description).label("lower_description"),
    postgresql_using="gin",
    postgresql_ops={"lower_description": "gin_trgm_ops"},
)


class PageEditor(Base):
    __tablename__ = "community_page_editor"
    __table_args__ = (Index("ix_community_page_editor_user_id", "user_id"),)

    page_id: Mapped[UUID] = mapped_column(
        ForeignKey("community_page.id", ondelete="CASCADE"), primary_key=True
    )
    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id"), primary_key=True
    )
    assigned_at: Mapped[datetime] = mapped_column(default=clock.now)


class PageSubscription(Base):
    __tablename__ = "community_page_subscription"
    __table_args__ = (
        Index("ix_community_page_subscription_user_id_page_id", "user_id", "page_id"),
    )

    page_id: Mapped[UUID] = mapped_column(
        ForeignKey("community_page.id", ondelete="CASCADE"), primary_key=True
    )
    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), primary_key=True
    )
    created_at: Mapped[datetime] = mapped_column(default=clock.now)


class Publication(Entity):
    """The same ID anchors feed notices and standalone page publications."""

    __tablename__ = "publication"
    __table_args__ = (
        CheckConstraint(
            "(kind = 'notice' AND listing_id = id AND listing_id IS NOT NULL "
            "AND page_id IS NULL AND author_id IS NULL AND body IS NULL "
            "AND forum_section_id IS NULL AND title IS NULL) OR "
            "(kind IN ('post', 'poll') AND listing_id IS NULL AND page_id IS NOT NULL "
            "AND author_id IS NOT NULL AND body IS NOT NULL "
            "AND forum_section_id IS NULL AND title IS NULL) OR "
            "(kind = 'topic' AND listing_id IS NULL AND page_id IS NULL "
            "AND author_id IS NOT NULL AND body IS NOT NULL "
            "AND forum_section_id IS NOT NULL AND title IS NOT NULL)",
            name="placement",
        ),
        CheckConstraint(
            "status IN ('published', 'hidden', 'deleted') "
            "AND (status = 'hidden') = (hide_source IS NOT NULL) "
            "AND (status = 'deleted') = (deleted_at IS NOT NULL) "
            "AND (hide_source IS NULL OR hide_source IN "
            "('automatic', 'headman', 'moderator'))",
            name="lifecycle",
        ),
        Index("ix_publication_page_id_created_at", "page_id", "created_at", "id"),
        Index("ix_publication_deleted_at", "deleted_at"),
        Index("ix_publication_forum_section", "forum_section_id", "created_at", "id"),
        Index(
            "ix_publication_forum_fts",
            "forum_search_vector",
            postgresql_using="gin",
            postgresql_where=text(
                "forum_section_id IS NOT NULL AND status = 'published'"
            ),
        ),
    )

    listing_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("listing.id"), unique=True
    )
    kind: Mapped[str] = mapped_column(String(16), default="notice")
    page_id: Mapped[UUID | None] = mapped_column(ForeignKey("community_page.id"))
    author_id: Mapped[UUID | None] = mapped_column(ForeignKey("identity_user.id"))
    body: Mapped[str | None]
    forum_section_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("forum_section.id")
    )
    title: Mapped[str | None]
    forum_search_vector: Mapped[str] = mapped_column(
        TSVECTOR, Computed(_forum_search_vector(FORUM_TOPIC_TEXT), persisted=True)
    )
    solved: Mapped[bool] = mapped_column(default=False)
    accepted_comment_id: Mapped[UUID | None] = mapped_column(
        ForeignKey(
            "publication_comment.id",
            ondelete="SET NULL",
            use_alter=True,
            name="fk_publication_accepted_comment_id",
        )
    )
    photo_ids: Mapped[list[UUID]] = mapped_column(ARRAY(Uuid), default=list)
    status: Mapped[str] = mapped_column(String(16), default=PostStatus.PUBLISHED)
    hide_source: Mapped[str | None] = mapped_column(String(16))
    # Audit decisions expire independently, as they do for listings and reviews.
    moderation_decision_id: Mapped[UUID | None]
    edited_at: Mapped[datetime | None]
    pinned_until: Mapped[datetime | None]
    closed: Mapped[bool] = mapped_column(default=False)
    deleted_at: Mapped[datetime | None]


class PublicationReactionKind(StrEnum):
    LIKE = "like"
    LOVE = "love"
    LAUGH = "laugh"
    WOW = "wow"
    SAD = "sad"


class PublicationReaction(Base):
    """One current choice per account and ordinary publication."""

    __tablename__ = "publication_reaction"
    __table_args__ = (
        CheckConstraint("kind IN ('like', 'love', 'laugh', 'wow', 'sad')", name="kind"),
        Index("ix_publication_reaction_user_id", "user_id"),
    )

    publication_id: Mapped[UUID] = mapped_column(
        ForeignKey("publication.id", ondelete="CASCADE"), primary_key=True
    )
    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), primary_key=True
    )
    kind: Mapped[str] = mapped_column(String(8))


class Poll(Base):
    __tablename__ = "publication_poll"

    publication_id: Mapped[UUID] = mapped_column(
        ForeignKey("publication.id", ondelete="CASCADE"), primary_key=True
    )
    options: Mapped[list[dict[str, str]]] = mapped_column(JSONB)
    anonymous: Mapped[bool]
    multiple: Mapped[bool]
    allow_changes: Mapped[bool]
    ends_at: Mapped[datetime | None]


class PollVote(Base):
    __tablename__ = "publication_poll_vote"
    __table_args__ = (
        Index(
            "uq_publication_poll_vote_account",
            "poll_id",
            "user_id",
            unique=True,
            postgresql_where=text("user_id IS NOT NULL"),
        ),
        Index("ix_publication_poll_vote_poll_id", "poll_id"),
        Index("ix_publication_poll_vote_user_id", "user_id"),
        CheckConstraint("cardinality(option_ids) > 0", name="nonempty"),
    )

    id: Mapped[UUID] = mapped_column(primary_key=True, server_default=func.uuidv7())
    poll_id: Mapped[UUID] = mapped_column(
        ForeignKey("publication_poll.publication_id", ondelete="CASCADE")
    )
    user_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("identity_user.id", ondelete="SET NULL")
    )
    option_ids: Mapped[list[UUID]] = mapped_column(ARRAY(Uuid))


class PublicationVersion(Entity):
    __tablename__ = "publication_version"
    __table_args__ = (
        Index("ix_publication_version_created_at", "created_at"),
        Index("ix_publication_version_publication_id", "publication_id"),
    )

    publication_id: Mapped[UUID] = mapped_column(
        ForeignKey("publication.id", ondelete="CASCADE")
    )
    body: Mapped[str]
    photo_ids: Mapped[list[UUID]] = mapped_column(ARRAY(Uuid))

    title: Mapped[str | None]
    poll: Mapped[dict[str, object] | None] = mapped_column(JSONB(none_as_null=True))


class ForumSection(Entity):
    __tablename__ = "forum_section"
    __table_args__ = (
        CheckConstraint("dormitory_id IS NULL OR faculty_id IS NULL", name="scope"),
    )

    name: Mapped[str]
    name_ru: Mapped[str]
    dormitory_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("university_dormitory.id")
    )
    faculty_id: Mapped[UUID | None] = mapped_column(ForeignKey("university_faculty.id"))
    archived: Mapped[bool] = mapped_column(default=False)


class PublicationComment(Entity):
    """An answer on any publication. Replies reference a root in the same thread."""

    __tablename__ = "publication_comment"
    __table_args__ = (
        UniqueConstraint("publication_id", "id"),
        ForeignKeyConstraint(
            ["publication_id", "parent_id"],
            ["publication_comment.publication_id", "publication_comment.id"],
            ondelete="CASCADE",
        ),
        CheckConstraint("parent_id IS DISTINCT FROM id", name="parent"),
        CheckConstraint(
            "status IN ('published', 'hidden', 'deleted') "
            "AND (status = 'hidden') = (hide_source IS NOT NULL) "
            "AND (status = 'deleted') = (deleted_at IS NOT NULL) "
            "AND (hide_source IS NULL OR hide_source IN "
            "('automatic', 'headman', 'moderator', 'editor')) "
            "AND (body IS NOT NULL OR status = 'deleted')",
            name="lifecycle",
        ),
        Index("ix_publication_comment_author_created", "author_id", "created_at"),
        Index("ix_publication_comment_thread", "publication_id", "created_at", "id"),
        Index("ix_publication_comment_parent", "publication_id", "parent_id"),
        Index("ix_publication_comment_deleted", "deleted_at"),
        Index(
            "ix_publication_comment_forum_fts",
            "forum_search_vector",
            postgresql_using="gin",
            postgresql_where=text("status = 'published'"),
        ),
    )

    publication_id: Mapped[UUID] = mapped_column(
        ForeignKey("publication.id", ondelete="CASCADE")
    )
    parent_id: Mapped[UUID | None]
    author_id: Mapped[UUID | None] = mapped_column(ForeignKey("identity_user.id"))
    body: Mapped[str | None]
    forum_search_vector: Mapped[str] = mapped_column(
        TSVECTOR, Computed(_forum_search_vector(FORUM_REPLY_TEXT), persisted=True)
    )
    status: Mapped[str] = mapped_column(String(16), default=PostStatus.PUBLISHED)
    hide_source: Mapped[str | None] = mapped_column(String(16))
    moderation_decision_id: Mapped[UUID | None]
    edited_at: Mapped[datetime | None]
    deleted_at: Mapped[datetime | None]


class CommentVersion(Entity):
    __tablename__ = "publication_comment_version"
    __table_args__ = (Index("ix_publication_comment_version_created", "created_at"),)

    comment_id: Mapped[UUID] = mapped_column(
        ForeignKey("publication_comment.id", ondelete="CASCADE"), index=True
    )
    body: Mapped[str]
