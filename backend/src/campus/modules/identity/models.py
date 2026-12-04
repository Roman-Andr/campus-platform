"""Identity tables: users with their profiles, one-time challenges and
rotating device credentials."""

from datetime import datetime
from enum import StrEnum
from uuid import UUID

from sqlalchemy import (
    BigInteger,
    CheckConstraint,
    ForeignKey,
    ForeignKeyConstraint,
    Index,
    LargeBinary,
    SmallInteger,
    String,
    UniqueConstraint,
    text,
)
from sqlalchemy.orm import Mapped, mapped_column

from campus.core import clock
from campus.core.anonymization import DELETED_USER_NAME
from campus.core.config import Locale
from campus.core.db import Base, Entity, LocalizedName
from campus.core.i18n import translate
from campus.modules.university import (
    CODE_MAX_LENGTH,
    CODE_PATTERN,
    AccountType,
    ReferenceVersion,
)


class User(Entity):
    """An account and its profile (specification, 5.1.1, module 2).

    The profile — campus city, faculty, course and an optional dormitory —
    is filled in after the first sign-in. An official list can prefill areas.
    The dormitory and the faculty must belong to the city: the composite
    foreign keys enforce it. An empty dormitory of a filled profile means
    "does not live in a dormitory".
    """

    __tablename__ = "identity_user"
    __table_args__ = (
        CheckConstraint("email = lower(email)", name="email_lowercase"),
        Index("ix_identity_user_created_at", "created_at"),
        # An official list can prefill one area before profile completion.
        CheckConstraint(
            "((city_id IS NOT NULL) ="
            " (faculty_id IS NOT NULL OR dormitory_id IS NOT NULL))"
            " AND (course IS NULL OR faculty_id IS NOT NULL)",
            name="profile_areas",
        ),
        CheckConstraint("course >= 1", name="course_positive"),
        CheckConstraint("area_privacy IN ('students', 'related')", name="area_privacy"),
        CheckConstraint("message_policy IN ('all', 'related')", name="message_policy"),
        ForeignKeyConstraint(
            ["city_id", "dormitory_id"],
            ["university_dormitory.city_id", "university_dormitory.id"],
            name="fk_identity_user_dormitory_of_city",
            ondelete="RESTRICT",
        ),
        ForeignKeyConstraint(
            ["city_id", "faculty_id"],
            ["university_faculty.city_id", "university_faculty.id"],
            name="fk_identity_user_faculty_of_city",
            ondelete="RESTRICT",
        ),
    )

    deletion_due_at: Mapped[datetime | None] = mapped_column(index=True)
    deletion_retry_at: Mapped[datetime | None]
    anonymized_at: Mapped[datetime | None]
    last_sign_in_at: Mapped[datetime | None]

    email: Mapped[str] = mapped_column(String(320), unique=True)
    first_name: Mapped[str] = mapped_column(String(100))
    last_name: Mapped[str] = mapped_column(String(100))
    account_type: Mapped[str] = mapped_column(String(16))
    status_confirmed_at: Mapped[datetime | None]
    status_opening_reminder_year: Mapped[int | None]
    status_final_reminder_year: Mapped[int | None]
    city_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("university_city.id", ondelete="RESTRICT"), index=True
    )
    dormitory_id: Mapped[UUID | None] = mapped_column(index=True)
    faculty_id: Mapped[UUID | None] = mapped_column(index=True)
    course: Mapped[int | None] = mapped_column(SmallInteger)
    # Who may start a personal dialog with this user: everybody or only
    # users with a permitted listing/interaction relation. Enforced by the
    # contact policy, not only by clients.
    message_policy: Mapped[str] = mapped_column(
        String(16), default="all", server_default=text("'all'")
    )
    # Who sees the dormitory, faculty and course on the public profile: every
    # student, or only the other side of an accepted interaction. Graduates
    # and former employees show none of them whatever the choice.
    area_privacy: Mapped[str] = mapped_column(
        String(8), default="students", server_default=text("'students'")
    )

    def display_names(self, locale: Locale) -> tuple[str, str]:
        if self.anonymized_at is not None:
            return translate(DELETED_USER_NAME, locale), ""
        return self.first_name, self.last_name

    @property
    def profile_complete(self) -> bool:
        """Whether the profile is filled in; required to publish and respond."""
        return self.faculty_id is not None and (
            self.course is not None
            or self.account_type in (AccountType.EMPLOYEE, "alumni", "former_employee")
        )


class TelegramLink(Base):
    """One Campus account per Telegram user and vice versa."""

    __tablename__ = "identity_telegram_link"

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), primary_key=True
    )
    telegram_user_id: Mapped[int] = mapped_column(BigInteger, unique=True)
    linked_at: Mapped[datetime] = mapped_column(default=clock.now)

    mini_app_linked: Mapped[bool] = mapped_column(server_default=text("true"))
    bot_chat_id: Mapped[int | None] = mapped_column(BigInteger, unique=True)
    bot_linked_at: Mapped[datetime | None]
    bot_locale: Mapped[str | None] = mapped_column(String(2))


class TelegramBotChallenge(Base):
    """One expiring link challenge per Campus account."""

    __tablename__ = "identity_telegram_bot_challenge"

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), primary_key=True
    )
    token_hash: Mapped[bytes] = mapped_column(LargeBinary, unique=True)
    expires_at: Mapped[datetime] = mapped_column(index=True)
    confirmation_hash: Mapped[bytes | None] = mapped_column(LargeBinary)
    telegram_user_id: Mapped[int | None] = mapped_column(BigInteger)
    chat_id: Mapped[int | None] = mapped_column(BigInteger)
    locale: Mapped[str | None] = mapped_column(String(2))


class TelegramBotUpdateReceipt(Base):
    __tablename__ = "identity_telegram_bot_update"

    update_id: Mapped[int] = mapped_column(
        BigInteger, primary_key=True, autoincrement=False
    )
    expires_at: Mapped[datetime] = mapped_column(index=True)


class TelegramLaunchUse(Base):
    """A successfully used signature, retained until it expires."""

    __tablename__ = "identity_telegram_launch_use"

    signature_hash: Mapped[bytes] = mapped_column(LargeBinary, primary_key=True)
    expires_at: Mapped[datetime] = mapped_column(index=True)


class UserEmail(Entity):
    """Verified addresses; User.email is the compatible primary-address cache."""

    __tablename__ = "identity_user_email"
    __table_args__ = (
        CheckConstraint("email = lower(email)", name="email_lowercase"),
        CheckConstraint("kind IN ('corporate', 'backup')", name="kind_valid"),
        Index(
            "uq_identity_user_email_backup",
            "user_id",
            unique=True,
            postgresql_where=text("kind = 'backup'"),
        ),
    )

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), index=True
    )
    email: Mapped[str] = mapped_column(String(320), unique=True)
    kind: Mapped[str] = mapped_column(String(16))
    verified_at: Mapped[datetime]


class SignInCode(Entity):
    __tablename__ = "identity_sign_in_code"
    __table_args__ = (
        UniqueConstraint(
            "email", "purpose", "user_id", postgresql_nulls_not_distinct=True
        ),
    )

    email: Mapped[str] = mapped_column(String(320))
    purpose: Mapped[str] = mapped_column(String(16), default="sign_in")
    user_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE")
    )
    code_hash: Mapped[str] = mapped_column(String(64))
    expires_at: Mapped[datetime]
    attempts: Mapped[int] = mapped_column(default=0)
    consumed_at: Mapped[datetime | None]


class Session(Entity):
    __tablename__ = "identity_session"

    user_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"), index=True)
    device_id: Mapped[UUID]
    device_name: Mapped[str | None] = mapped_column(String(100))
    platform: Mapped[str] = mapped_column(String(16))
    revoked_at: Mapped[datetime | None]
    revoked_by_block_id: Mapped[UUID | None] = mapped_column(
        ForeignKey("moderation_account_block.id", ondelete="SET NULL")
    )
    # When a web panel session passed the second factor; empty otherwise.
    second_factor_at: Mapped[datetime | None]


class RefreshToken(Entity):
    __tablename__ = "identity_refresh_token"

    session_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_session.id"), index=True
    )
    token_hash: Mapped[str] = mapped_column(String(64), unique=True)
    expires_at: Mapped[datetime]
    used_at: Mapped[datetime | None]


class SignInActivity(Base):
    """A successful token issuance without session or credential data."""

    __tablename__ = "identity_sign_in_activity"

    # A refresh holds the session lock while sign-in can hold the user lock
    # and wait for that session. An FK check here would invert that order.
    # The live session supplies the user ID and erase_identity deletes the log.
    user_id: Mapped[UUID] = mapped_column(primary_key=True)
    occurred_at: Mapped[datetime] = mapped_column(primary_key=True, index=True)


class SecondFactor(Entity):
    """The TOTP second factor of a moderator or administrator (RFC 6238).

    The secret is sealed with ``CAMPUS_SECOND_FACTOR_ENCRYPTION_KEYS`` and
    bound to the user, never stored in plain text. An empty ``confirmed_at``
    marks an enrollment waiting for its first code. ``last_used_step`` is
    the TOTP time step of the last accepted code: an older or equal step is
    rejected, so an accepted code cannot be used again. Wrong TOTP and
    recovery codes share one counter; reaching the limit sets
    ``locked_until``.
    """

    __tablename__ = "identity_second_factor"
    __table_args__ = (
        CheckConstraint("failed_attempts >= 0", name="failed_attempts_not_negative"),
    )

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), unique=True
    )
    secret_sealed: Mapped[bytes] = mapped_column(LargeBinary)
    confirmed_at: Mapped[datetime | None]
    last_used_step: Mapped[int | None] = mapped_column(BigInteger)
    failed_attempts: Mapped[int] = mapped_column(default=0, server_default=text("0"))
    locked_until: Mapped[datetime | None]


class RecoveryCode(Entity):
    """A one-time recovery code of the second factor; only its HMAC is kept."""

    __tablename__ = "identity_recovery_code"
    __table_args__ = (UniqueConstraint("user_id", "code_hash"),)

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE")
    )
    code_hash: Mapped[str] = mapped_column(String(64))
    used_at: Mapped[datetime | None]


class SkillTag(ReferenceVersion, LocalizedName, Entity):
    """A skill of the common tag reference (specification, 5.1.1, module 10,
    item 2): what a user can do or wants to learn."""

    __tablename__ = "identity_skill_tag"
    __table_args__ = (CheckConstraint(f"code ~ '{CODE_PATTERN}'", name="code_format"),)

    code: Mapped[str] = mapped_column(String(CODE_MAX_LENGTH), unique=True)


class SkillKind(StrEnum):
    """Which list of the profile a skill is in."""

    CAN = "can"
    WANTS = "wants"


class UserSkill(Base):
    """A skill tag in one of the profile lists (specification, 5.1.1,
    module 2, item 1); a list is replaced whole."""

    __tablename__ = "identity_user_skill"
    __table_args__ = (CheckConstraint("kind IN ('can', 'wants')", name="kind"),)

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), primary_key=True
    )
    kind: Mapped[str] = mapped_column(String(8), primary_key=True)
    tag_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_skill_tag.id", ondelete="RESTRICT"),
        primary_key=True,
        index=True,
    )


class HiddenSkillMatch(Base):
    """A directional dismissal of a skill suggestion."""

    __tablename__ = "identity_hidden_skill_match"
    __table_args__ = (CheckConstraint("user_id <> match_id", name="different_users"),)

    user_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), primary_key=True
    )
    match_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), primary_key=True, index=True
    )


class NameChange(Entity):
    """One change of the user's name (specification, 5.1.1, module 1,
    item 2). Append-only: a database trigger rejects updates and deletes."""

    __tablename__ = "identity_name_change"
    __table_args__ = (Index("ix_identity_name_change_user", "user_id", "created_at"),)

    user_id: Mapped[UUID] = mapped_column(ForeignKey("identity_user.id"))
    old_first_name: Mapped[str] = mapped_column(String(100))
    old_last_name: Mapped[str] = mapped_column(String(100))
    new_first_name: Mapped[str] = mapped_column(String(100))
    new_last_name: Mapped[str] = mapped_column(String(100))


class Block(Base):
    """A personal blacklist entry: ``blocker_id`` refuses ``blocked_id``.

    A block is directional in storage and mutual in effect: the contact
    policy rejects personal messages and responses in both directions, and
    hides each author's listings from the other. Existing interactions stay
    readable and completable; blocking never cancels them.
    """

    __tablename__ = "identity_block"
    __table_args__ = (
        CheckConstraint("blocker_id <> blocked_id", name="not_self"),
        Index("ix_identity_block_blocked_id", "blocked_id"),
    )

    blocker_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), primary_key=True
    )
    blocked_id: Mapped[UUID] = mapped_column(
        ForeignKey("identity_user.id", ondelete="CASCADE"), primary_key=True
    )
    created_at: Mapped[datetime] = mapped_column(default=clock.now)
