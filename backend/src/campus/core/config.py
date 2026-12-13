"""Application settings read from environment variables."""

import base64
import binascii
import math
import re
from datetime import date, time, timedelta
from enum import StrEnum
from functools import lru_cache
from ipaddress import ip_address, ip_network
from pathlib import Path
from typing import Annotated, Literal, Self
from urllib.parse import urlsplit
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from limits import parse_many
from packaging.version import InvalidVersion, Version
from pydantic import AnyHttpUrl, Field, SecretStr, field_validator, model_validator
from pydantic_settings import BaseSettings, NoDecode, SettingsConfigDict
from sqlalchemy.engine import make_url
from sqlalchemy.exc import ArgumentError

from campus.core.assistant_guard_config import DEFAULT_PHRASE_RULES, PhraseRules

ENCRYPTION_KEY_SIZE = 32
AI_MAX_DAILY_REQUESTS = 2**31 - 1  # PostgreSQL integer request counter.
AI_MAX_QUOTA_TOKENS = 2**53 - 1  # Exactly representable by the admin client.
# Specification, 5.3.2: moderation and audit records are kept for three years.
# Three calendar years span at most 1096 days; the purge function in the
# database refuses anything shorter.
AUDIT_RETENTION_MINIMUM = timedelta(days=1096)
DASHBOARD_MAU_DAYS = 30


def encryption_key(value: SecretStr) -> bytes:
    """Decode a base64 AES-256 key of the settings."""
    try:
        key = base64.b64decode(value.get_secret_value(), validate=True)
    except binascii.Error:
        raise ValueError("An encryption key must be base64") from None
    if len(key) != ENCRYPTION_KEY_SIZE:
        msg = f"An encryption key must be {ENCRYPTION_KEY_SIZE} bytes"
        raise ValueError(msg)
    return key


type Environment = Literal["development", "test", "staging", "production"]
type LogLevel = Literal["DEBUG", "INFO", "WARNING", "ERROR", "CRITICAL"]
type LogFormat = Literal["json", "console"]
type Locale = Literal["ru", "en"]
type SmtpSecurity = Literal["none", "starttls", "tls"]


class ClientPlatform(StrEnum):
    """Client applications, sent in the ``X-Client-Platform`` header."""

    ANDROID = "android"
    WEB = "web"
    DESKTOP = "desktop"
    TELEGRAM = "telegram"
    ADMIN = "admin"


class Settings(BaseSettings):
    """All runtime parameters of the API, worker and scheduler.

    Every field is read from a ``CAMPUS_``-prefixed environment variable,
    e.g. ``CAMPUS_LOG_LEVEL``. A local ``.env`` file is read as a fallback.
    An empty value means "not set", so the default applies.
    """

    model_config = SettingsConfigDict(
        env_prefix="CAMPUS_",
        env_file=".env",
        env_file_encoding="utf-8",
        env_ignore_empty=True,
        extra="ignore",
        frozen=True,
    )

    environment: Environment = "development"
    release: str | None = Field(
        default=None, description="Build identifier, e.g. a git commit SHA."
    )

    log_level: LogLevel = "INFO"
    log_format: LogFormat = Field(
        default="json", description="'console' is for local development only."
    )
    log_directory: Path | None = None
    log_retention: timedelta = Field(default=timedelta(days=30), gt=timedelta())
    log_max_bytes: int = Field(default=10 * 1024 * 1024, ge=1024)
    log_backup_count: int = Field(default=30, ge=1)

    api_host: str = "127.0.0.1"
    api_port: int = Field(default=8000, ge=1, le=65535)
    trusted_proxies: str = Field(
        default="127.0.0.1",
        description=(
            "Reverse proxies whose X-Forwarded-For and X-Forwarded-Proto are"
            " trusted: comma-separated addresses and networks, e.g."
            " 127.0.0.1,172.16.0.0/12, or * for any peer. Requests from other"
            " peers keep their socket address."
        ),
    )

    metrics_host: str = "127.0.0.1"
    metrics_port: int | None = Field(default=None, ge=1, le=65535)
    metrics_scrape_timeout: float = Field(default=3.0, gt=0)
    metrics_http_buckets: tuple[float, ...] = (
        0.005,
        0.01,
        0.025,
        0.05,
        0.075,
        0.1,
        0.15,
        0.2,
        0.3,
        0.5,
        0.8,
        1,
        2.5,
        5,
    )

    @field_validator("metrics_http_buckets")
    @classmethod
    def _check_metrics_buckets(cls, value: tuple[float, ...]) -> tuple[float, ...]:
        if not value or any(not math.isfinite(v) or v <= 0 for v in value):
            raise ValueError("Metrics buckets must be finite and positive")
        if tuple(sorted(set(value))) != value:
            raise ValueError("Metrics buckets must be strictly increasing")
        return value

    database_url: SecretStr | None = Field(
        default=None,
        description=(
            "PostgreSQL URL, e.g. postgresql+asyncpg://user:password@host:5432/db;"
            " a postgresql:// URL is switched to the asyncpg driver."
        ),
    )
    dashboard_default_days: int = Field(default=30, gt=0)
    dashboard_max_days: int = Field(default=366, gt=0)
    dashboard_timezone: str = "Europe/Moscow"
    dashboard_ai_chat_input_usd_per_million: float | None = Field(
        default=None, ge=0, allow_inf_nan=False
    )
    dashboard_ai_chat_output_usd_per_million: float | None = Field(
        default=None, ge=0, allow_inf_nan=False
    )
    dashboard_ai_embedding_usd_per_million: float | None = Field(
        default=None, ge=0, allow_inf_nan=False
    )

    ai_model: str = ""
    ai_embedding_model: str = ""
    ai_embedding_base_url: AnyHttpUrl | None = None
    ai_embedding_api_key: SecretStr | None = None
    ai_embedding_local: bool = False
    assistant_history_retention: timedelta = Field(
        default=timedelta(days=30), gt=timedelta(0)
    )
    assistant_conversation_limit: int = Field(default=100, gt=0)
    assistant_temporary_retry_ttl: timedelta = Field(
        default=timedelta(minutes=10), gt=timedelta(0), le=timedelta(minutes=15)
    )
    assistant_temporary_retry_limit: int = Field(default=64, gt=0, le=256)
    assistant_context_messages: int = Field(default=12, ge=0)
    assistant_context_tokens: int = Field(default=8192, ge=0)
    assistant_message_chars: int = Field(default=2000, gt=0)
    assistant_photo_limit: int = Field(default=4, gt=0, le=10)
    assistant_photo_staged_limit: int = Field(default=12, gt=0)
    assistant_document_max_bytes: int = Field(default=5 * 1024**2, gt=0, le=8 * 1024**2)
    assistant_document_preview_chars: int = Field(default=32_000, gt=0, le=64_000)
    assistant_document_excerpt_chars: int = Field(default=4000, gt=0, le=8000)
    assistant_document_max_pdf_pages: int = Field(default=40, gt=0, le=100)
    assistant_document_max_expanded_bytes: int = Field(
        default=24 * 1024**2, gt=0, le=50 * 1024**2
    )
    assistant_document_max_archive_entries: int = Field(default=256, gt=0, le=1000)
    assistant_document_memory_bytes: int = Field(
        default=256 * 1024**2, ge=64 * 1024**2, le=512 * 1024**2
    )
    assistant_document_read_timeout: timedelta = Field(
        default=timedelta(seconds=15), gt=timedelta(0), le=timedelta(seconds=60)
    )
    assistant_document_parse_timeout: timedelta = Field(
        default=timedelta(seconds=6), gt=timedelta(0), le=timedelta(seconds=30)
    )
    assistant_document_previews_per_minute: int = Field(default=6, gt=0, le=60)
    assistant_document_concurrency: int = Field(default=2, gt=0, le=8)
    assistant_action_ttl: timedelta = Field(
        default=timedelta(minutes=10), gt=timedelta()
    )
    assistant_action_limit: int = Field(default=3, gt=0)
    assistant_clarification_limit: int = Field(default=3, gt=0)
    assistant_read_calls: int = Field(default=4, gt=0)
    assistant_meeting_room_scan_limit: int = Field(default=32, ge=1, le=100)
    assistant_read_result_bytes: int = Field(default=4096, ge=128)
    assistant_guard_phrases: PhraseRules = Field(
        default_factory=DEFAULT_PHRASE_RULES.copy,
    )
    assistant_guard_min_matches: int = Field(default=2, ge=1, le=2)

    @field_validator("assistant_guard_phrases")
    @classmethod
    def _validate_guard_phrases(cls, rules: PhraseRules) -> PhraseRules:
        if rules.keys() != DEFAULT_PHRASE_RULES.keys():
            raise ValueError("Provide phrase rules for every assistant guard intent")
        for patterns in rules.values():
            for pattern in patterns:
                if not pattern.strip():
                    raise ValueError("Assistant guard patterns must be nonempty")
                try:
                    re.compile(pattern)
                except re.error as exc:
                    raise ValueError("Invalid assistant guard pattern") from exc
        return rules

    ai_timeout: float = Field(default=15.0, gt=0, allow_inf_nan=False)
    ai_provider_cooldown_seconds: int = Field(default=30, gt=0)
    ai_translation_cache_seconds: int = Field(default=86_400, gt=0)
    ai_summary_cache_seconds: int = Field(default=86_400, gt=0)
    ai_summary_max_chat_messages: int = Field(default=30, gt=0)
    ai_summary_max_forum_replies: int = Field(default=50, gt=0)
    ai_summary_max_characters: int = Field(default=6000, gt=0)
    campus_search_query_max_length: int = Field(default=200, gt=0)
    campus_search_candidates: int = Field(default=60, ge=1, le=100)
    forum_embedding_cron: str = "* * * * *"
    forum_embedding_batch_size: int = Field(default=16, ge=1)
    reference_max_bytes: int = Field(default=20 * 1024**2, ge=1, le=20 * 1024**2)
    reference_upload_ttl: timedelta = Field(
        default=timedelta(minutes=30), gt=timedelta(0)
    )
    reference_max_expanded_bytes: int = Field(default=50 * 1024**2, gt=0)
    reference_max_extracted_chars: int = Field(default=2_000_000, gt=0)
    reference_chunk_chars: int = Field(default=1200, ge=2)
    reference_chunk_overlap: int = Field(default=150, ge=0)
    reference_result_limit: int = Field(default=5, gt=0)
    reference_query_terms: int = Field(default=24, gt=0, le=100)
    reference_lexical_threshold: float = Field(default=0.01, gt=0, le=1)
    reference_semantic_threshold: float = Field(default=0.65, gt=0, le=1)
    reference_index_batch_size: int = Field(default=30, gt=0)
    reference_index_cron: str = "*/2 * * * *"

    @model_validator(mode="after")
    def _check_reference_overlap(self) -> Self:
        if self.reference_chunk_overlap >= self.reference_chunk_chars // 2:
            raise ValueError("Reference overlap must be smaller than half a chunk")
        return self

    ai_embedding_timeout: float = Field(default=0.3, gt=0, allow_inf_nan=False)
    listing_search_rrf_k: int = Field(default=60, gt=0)
    listing_search_candidates: int = Field(default=60, ge=1, le=100)
    listing_search_vector_sql_timeout_ms: int = Field(default=150, gt=0)
    listing_search_min_similarity: float = Field(default=0.35, ge=0, le=1)
    listing_embedding_cron: str = "* * * * *"
    listing_embedding_batch_size: int = Field(default=32, ge=1)
    listing_embedding_timeout: float = Field(default=5.0, gt=0, allow_inf_nan=False)
    ai_max_output_tokens: int = Field(default=1024, gt=0)
    ai_prompt_overhead_tokens: int = Field(default=32, gt=0)
    ai_daily_requests: int = Field(default=30, gt=0, le=AI_MAX_DAILY_REQUESTS)
    ai_daily_tokens: int = Field(default=50_000, gt=0, le=AI_MAX_QUOTA_TOKENS)
    ai_monthly_tokens: int = Field(default=10_000_000, gt=0, le=AI_MAX_QUOTA_TOKENS)
    ai_embedding_reserve_tokens: int = Field(
        default=2_000_000, ge=0, le=AI_MAX_QUOTA_TOKENS
    )
    ai_monthly_alert_percent: int = Field(default=80, gt=0, le=100)

    @model_validator(mode="after")
    def _check_embedding_endpoint(self) -> Self:
        key = self.ai_embedding_api_key
        has_key = key is not None and bool(key.get_secret_value().strip())
        if (self.ai_embedding_base_url is not None) != has_key:
            raise ValueError("The embedding base URL and API key must be set together")
        if self.ai_embedding_local and self.ai_embedding_base_url is None:
            raise ValueError("Local embeddings require a dedicated embedding endpoint")
        return self

    @model_validator(mode="after")
    def _check_ai_reserve(self) -> Self:
        if self.ai_embedding_reserve_tokens > self.ai_monthly_tokens:
            raise ValueError("The embedding reserve cannot exceed the AI monthly quota")
        return self

    database_pool_size: int = Field(default=10, ge=1)
    database_max_overflow: int = Field(default=10, ge=0)
    database_pool_timeout: float = Field(
        default=30.0, gt=0, description="Seconds to wait for a free connection."
    )

    status_window_start: tuple[int, int] = Field(
        default=(9, 1), description="Annual confirmation opens: [month, day]."
    )
    status_window_end: tuple[int, int] = Field(
        default=(10, 31), description="Last day of annual confirmation: [month, day]."
    )

    annual_status_final_reminder_days: int = Field(
        default=7,
        ge=1,
        description="Days before the last local day to send a reminder.",
    )

    @model_validator(mode="after")
    def _check_status_window(self) -> Self:
        start = date(2001, *self.status_window_start)
        end = date(2001, *self.status_window_end)
        if start > end:
            raise ValueError(
                "The annual confirmation window must end in the same year."
            )
        return self

    default_locale: Locale = Field(
        default="ru",
        description="Language of messages when Accept-Language matches none.",
    )
    client_min_versions: dict[ClientPlatform, str] = Field(
        default_factory=dict,
        description=(
            "Oldest supported client version per platform, as JSON, e.g."
            ' {"android": "1.2.0"}; older clients must update.'
        ),
    )
    idempotency_key_ttl: timedelta = Field(
        default=timedelta(hours=24),
        gt=timedelta(0),
        description="How long an Idempotency-Key and its response are kept.",
    )
    idempotency_encryption_keys: Annotated[list[SecretStr], NoDecode] = Field(
        default_factory=list,
        description=(
            "Keys that encrypt stored idempotent responses (AES-256-GCM):"
            " comma-separated base64 32-byte keys. The first one encrypts, all"
            " decrypt; required by endpoints that change data."
        ),
    )
    page_size_default: int = Field(default=20, ge=1)
    page_size_max: int = Field(default=100, ge=1)
    skill_embedding_cron: str = "* * * * *"
    skill_embedding_batch_size: int = Field(default=16, ge=1)
    skill_embedding_timeout: float = Field(default=5.0, gt=0, allow_inf_nan=False)
    skill_match_min_similarity: float = Field(default=0.8, ge=0, le=1)
    skill_match_preview_size: int = Field(default=3, ge=1)
    skill_match_min_matches: int = Field(
        default=2, ge=2, description="Total matching tags across both directions."
    )
    cursor_secret_key: SecretStr | None = Field(
        default=None,
        min_length=32,
        description=(
            "Key that signs list page cursors with HMAC-SHA256, at least 32"
            " characters; required by list endpoints. Generate with"
            " `openssl rand -hex 32`."
        ),
    )
    feed_snapshot_ttl: timedelta = Field(
        default=timedelta(minutes=15),
        gt=timedelta(0),
        description=(
            "How long a feed snapshot stays valid; a cursor with an older"
            " snapshot is rejected."
        ),
    )
    redis_url: SecretStr | None = Field(
        default=None,
        description=(
            "Redis URL of the task broker, e.g. redis://:password@host:6379/0;"
            " required by the worker and the scheduler."
        ),
    )

    telegram_bot_token: SecretStr | None = Field(
        default=None, description="BotFather token shared by the bot and Mini App."
    )
    telegram_init_data_max_age: timedelta = Field(
        default=timedelta(hours=24),
        gt=timedelta(0),
        description="Maximum age of signed Telegram Mini App launch data.",
    )

    telegram_bot_username: str | None = Field(
        default=None, pattern=r"^[A-Za-z0-9_]{5,32}$"
    )
    telegram_bot_mode: Literal["webhook", "polling"] = "webhook"
    telegram_webhook_secret: SecretStr | None = None
    telegram_bot_api_url: AnyHttpUrl = AnyHttpUrl("https://api.telegram.org")
    telegram_bot_proxy: SecretStr | None = None
    telegram_web_app_url: AnyHttpUrl | None = None
    telegram_main_mini_app: bool = False
    telegram_app_name: str | None = Field(default=None, pattern=r"^[A-Za-z0-9_]{3,30}$")
    telegram_bot_link_ttl: timedelta = Field(
        default=timedelta(minutes=10), gt=timedelta(0)
    )
    # 48 bytes encode to Telegram's maximum of 64 base64url characters.
    telegram_bot_link_token_bytes: int = Field(default=32, ge=16, le=48)
    telegram_bot_update_retention: timedelta = Field(
        default=timedelta(days=2), ge=timedelta(days=1)
    )
    telegram_bot_timeout: float = Field(default=5, gt=0)
    telegram_bot_poll_timeout: int = Field(default=25, ge=1, le=50)
    telegram_bot_messages_per_second: int = Field(default=25, ge=1, le=30)
    telegram_bot_chat_interval_ms: int = Field(default=1000, ge=1000)

    auth_secret_key: SecretStr | None = Field(default=None, min_length=32)
    registration_guard_secret: SecretStr | None = Field(default=None, min_length=32)
    registration_guard_retention: timedelta = Field(
        default=timedelta(days=3 * 365), gt=timedelta(0)
    )
    # Time-bank amounts are stored in half-points (specification, appendix 4).
    points_start_units: int = Field(default=6, ge=0)
    points_min_available_units: int = Field(default=-6, ge=-6, le=0)
    points_no_meeting_pair_units: int = Field(default=4, ge=0)
    points_no_meeting_recipient_units: int = Field(default=12, ge=0)
    points_dispute_window: timedelta = Field(default=timedelta(days=7), gt=timedelta(0))

    account_deletion_delay: timedelta = Field(
        default=timedelta(days=30), gt=timedelta(0)
    )
    inactive_account_retention: timedelta = Field(
        default=timedelta(days=3 * 365), gt=timedelta(0)
    )
    account_deletion_retry: timedelta = Field(
        default=timedelta(minutes=15), gt=timedelta(0)
    )
    account_deletion_batch: int = Field(default=100, gt=0)
    account_deletion_cron: str = "* * * * *"

    access_token_ttl: timedelta = Field(default=timedelta(minutes=15), gt=timedelta(0))
    refresh_token_ttl: timedelta = Field(default=timedelta(days=30), gt=timedelta(0))
    sign_in_code_ttl: timedelta = Field(default=timedelta(minutes=10), gt=timedelta(0))
    sign_in_code_max_attempts: int = Field(default=5, ge=1)
    sign_in_email_limits: str = "3/15 minutes;10/day"
    sign_in_ip_limits: str = "60/minute"
    # Retention of credentials, deleted by the cleanup task (CLEANUP_CRON).
    sign_in_code_retention: timedelta = Field(
        default=timedelta(days=1),
        ge=timedelta(0),
        description="How long a sign-in code is kept after it expires.",
    )
    refresh_token_reuse_window: timedelta = Field(
        default=timedelta(days=30),
        ge=timedelta(0),
        description=(
            "How long a used refresh token of a live session is kept after it"
            " expires: its reuse within this window revokes the session."
        ),
    )
    session_retention: timedelta = Field(
        default=timedelta(days=7),
        ge=timedelta(0),
        description=(
            "How long a revoked or expired session is kept with its refresh tokens."
        ),
    )

    # Web panel of moderators and administrators (specification, 5.5.4;
    # Appendix 4): a short session and a mandatory TOTP second factor.
    panel_allowed_origins: list[str] = Field(
        default_factory=list,
        description="Additional exact origins allowed for panel cookies and CORS.",
    )
    web_allowed_origins: list[str] = Field(
        default_factory=list,
        description="Exact origins allowed for student web cookies and CORS.",
    )
    panel_session_ttl: timedelta = Field(
        default=timedelta(hours=12),
        gt=timedelta(0),
        description="Longest life of a web panel session from its sign-in.",
    )
    panel_session_idle_timeout: timedelta = Field(
        default=timedelta(minutes=30),
        gt=timedelta(0),
        description="A web panel session without activity this long ends.",
    )
    second_factor_recovery_codes: int = Field(
        default=10, ge=1, description="Recovery codes issued with the second factor."
    )
    second_factor_max_attempts: int = Field(
        default=5,
        ge=1,
        description="Wrong TOTP or recovery codes in a row before input is locked.",
    )
    second_factor_lockout: timedelta = Field(
        default=timedelta(minutes=15),
        gt=timedelta(0),
        description="How long second factor input stays locked after the attempts.",
    )
    second_factor_valid_window: int = Field(
        default=1,
        ge=0,
        le=2,
        description="TOTP time steps accepted before and after the current one.",
    )
    second_factor_issuer: str = Field(
        default="Campus",
        min_length=1,
        max_length=64,
        description="Issuer shown by authenticator apps.",
    )
    second_factor_encryption_keys: Annotated[list[SecretStr], NoDecode] = Field(
        default_factory=list,
        description=(
            "Keys that encrypt TOTP secrets (AES-256-GCM): comma-separated"
            " base64 32-byte keys. The first one encrypts, all decrypt; required"
            " by second factor endpoints. Secrets live as long as the second"
            " factor, so keep an old key until no secret is sealed with it."
        ),
    )

    profile_max_course: int = Field(
        default=6,
        ge=1,
        description="Highest year of study a student may give in the profile.",
    )
    profile_skills_max: int = Field(
        default=30,
        ge=1,
        description="Most skill tags in each skill list of a profile.",
    )
    name_change_interval: timedelta = Field(
        default=timedelta(days=90),
        ge=timedelta(0),
        description="Shortest time between two name changes (Appendix 4).",
    )

    @field_validator("telegram_webhook_secret")
    @classmethod
    def _validate_telegram_secret(cls, value: SecretStr | None) -> SecretStr | None:
        if value is not None and not re.fullmatch(
            r"[A-Za-z0-9_-]{1,256}", value.get_secret_value()
        ):
            raise ValueError("Invalid Telegram webhook secret format.")
        return value

    @field_validator("panel_allowed_origins", "web_allowed_origins")
    @classmethod
    def _check_browser_origins(cls, values: list[str]) -> list[str]:
        for value in values:
            origin = urlsplit(value)
            if (
                origin.scheme not in {"http", "https"}
                or not origin.hostname
                or "*" in origin.hostname
                or origin.username is not None
                or value != f"{origin.scheme}://{origin.netloc}"
            ):
                raise ValueError("Browser origins must be exact HTTP(S) origins")
        return values

    @field_validator("trusted_proxies")
    @classmethod
    def _check_trusted_proxies(cls, value: str) -> str:
        entries = [entry.strip() for entry in value.split(",")]
        if entries == ["*"]:
            return "*"
        for entry in entries:
            # uvicorn silently treats malformed entries as host names.
            if "/" in entry:
                ip_network(entry)
            else:
                ip_address(entry)
        return ",".join(entries)

    @field_validator(
        "idempotency_encryption_keys", "second_factor_encryption_keys", mode="before"
    )
    @classmethod
    def _split_encryption_keys(cls, value: object) -> object:
        if isinstance(value, str):
            return [key.strip() for key in value.split(",") if key.strip()]
        return value

    @field_validator("idempotency_encryption_keys", "second_factor_encryption_keys")
    @classmethod
    def _check_encryption_keys(cls, value: list[SecretStr]) -> list[SecretStr]:
        keys = [encryption_key(key) for key in value]
        if len(set(keys)) != len(keys):
            raise ValueError("Encryption keys must be different")
        return value

    @field_validator("sign_in_email_limits", "sign_in_ip_limits")
    @classmethod
    def _check_rate_limits(cls, value: str) -> str:
        if not parse_many(value):
            raise ValueError("At least one rate limit is required")
        return value

    # Background jobs: outbox messages and deadlines (specification, 4.3, 5.2).
    outbox_poll_interval: float = Field(
        default=0.2, gt=0, description="Seconds between outbox polls when idle."
    )
    job_batch_size: int = Field(
        default=100, ge=1, description="Jobs run per pass before polling again."
    )
    job_max_attempts: int = Field(
        default=10, ge=1, description="Attempts before a job is marked failed."
    )
    job_retry_base_delay: timedelta = Field(
        default=timedelta(seconds=10),
        gt=timedelta(0),
        description="Delay before the first retry; doubles with every attempt.",
    )
    job_retry_max_delay: timedelta = Field(
        default=timedelta(hours=1),
        gt=timedelta(0),
        description="Upper bound of the retry delay.",
    )
    outbox_retention: timedelta = Field(
        default=timedelta(days=7),
        gt=timedelta(0),
        description="How long successfully processed outbox messages are kept.",
    )
    deadline_retention: timedelta = Field(
        default=timedelta(days=7),
        gt=timedelta(0),
        description="How long finished deadlines are kept.",
    )
    audit_retention: timedelta = Field(
        default=AUDIT_RETENTION_MINIMUM,
        ge=AUDIT_RETENTION_MINIMUM,
        description=(
            "How long records of moderator and administrator actions are"
            " kept; three years at least (the database refuses less)."
        ),
    )
    deadlines_cron: str = Field(
        default="* * * * *", description="When due deadlines are processed (UTC)."
    )
    data_export_cron: str = Field(
        default="* * * * *", description="When user exports are processed (UTC)."
    )
    data_export_ttl: timedelta = Field(
        default=timedelta(days=7),
        ge=timedelta(seconds=1),
        le=timedelta(days=7),
        description="Lifetime of a ready export, capped by the S3 signing limit.",
    )
    cleanup_cron: str = Field(
        default="30 3 * * *", description="When expired records are deleted (UTC)."
    )
    cleanup_batch_size: int = Field(default=500, ge=1, le=10_000)
    cleanup_max_batches: int = Field(default=10, ge=1)
    cleanup_handler_timeout: timedelta = Field(
        default=timedelta(minutes=5), gt=timedelta()
    )
    annual_status_reminders_cron: str = Field(default="0 * * * *")
    annual_status_transitions_cron: str = Field(default="0 0 * * *")
    worker_shutdown_timeout: timedelta = Field(
        default=timedelta(seconds=20),
        ge=timedelta(0),
        description="How long a stopping worker waits for running jobs and tasks "
        "before cancelling them; below the stop grace period of the container.",
    )

    s3_endpoint_url: str | None = None
    s3_region: str = "us-east-1"
    s3_bucket: str = "campus-private"
    s3_access_key: SecretStr | None = None
    s3_secret_key: SecretStr | None = None
    affiliation_list_secret: SecretStr | None = None
    affiliation_list_max_bytes: int = Field(
        default=5 * 1024 * 1024, ge=1, le=5 * 1024 * 1024
    )
    affiliation_list_upload_ttl: timedelta = Field(
        default=timedelta(minutes=5), ge=timedelta(seconds=1), le=timedelta(hours=1)
    )
    affiliation_list_processing_ttl: timedelta = Field(
        default=timedelta(days=1), gt=timedelta(0)
    )
    affiliation_list_error_limit: int = Field(default=200, ge=1)

    @field_validator("affiliation_list_secret")
    @classmethod
    def _affiliation_list_secret(cls, value: SecretStr | None) -> SecretStr | None:
        if value is not None:
            encryption_key(value)
        return value

    photo_max_bytes: int = Field(default=10 * 1024 * 1024, ge=1, le=10 * 1024 * 1024)
    photo_max_pixels: int = Field(default=40_000_000, ge=1)
    photo_listing_limit: int = Field(default=10, ge=1, le=10)
    photo_preview_size: int = Field(default=480, ge=1)
    photo_jpeg_quality: int = Field(default=85, ge=1, le=95)
    photo_upload_ttl: timedelta = Field(
        default=timedelta(minutes=15), ge=timedelta(seconds=1), le=timedelta(days=7)
    )
    photo_read_ttl: timedelta = Field(
        default=timedelta(minutes=5), ge=timedelta(seconds=1), le=timedelta(days=7)
    )
    photo_unattached_ttl: timedelta = Field(default=timedelta(days=1), gt=timedelta(0))

    calendar_cancellation_retention: timedelta = Field(
        default=timedelta(days=30), gt=timedelta(0)
    )
    calendar_web_app_url: AnyHttpUrl | None = None

    saved_search_limit: int = Field(default=10, ge=1)
    saved_search_interval: timedelta = Field(
        default=timedelta(hours=1), gt=timedelta(0)
    )
    food_lifetime_minutes: int = Field(default=24 * 60, gt=0)
    listing_lifetime: timedelta = Field(default=timedelta(days=30), gt=timedelta(0))
    listing_archive_retention: timedelta = Field(
        default=timedelta(days=365),
        gt=timedelta(0),
        description=(
            "How long an expired, completed or cancelled listing keeps its"
            " description and photos; counted from when it entered the archive."
        ),
    )
    listing_archive_cleanup_batch: int = Field(
        default=50,
        ge=1,
        description="Archived listings selected per cleanup batch.",
    )
    listing_archive_cleanup_limit: int = Field(
        default=1000,
        ge=1,
        description="Most archived listings cleaned in one cleanup run.",
    )
    listing_response_timeout: timedelta = Field(
        default=timedelta(hours=24), gt=timedelta(0)
    )
    # How long an accepted item reservation lasts until a meeting is scheduled
    # (appendix 4); a scheduled meeting extends it to the meeting time.
    listing_reservation_timeout: timedelta = Field(
        default=timedelta(hours=48), gt=timedelta(0)
    )
    listing_publication_limit: int = Field(default=10, ge=1)
    listing_publication_window: timedelta = Field(
        default=timedelta(days=1), gt=timedelta(0)
    )
    listing_response_limit: int = Field(default=30, ge=1)
    listing_response_window: timedelta = Field(
        default=timedelta(hours=1), gt=timedelta(0)
    )
    club_coeditor_limit: int = Field(default=10, ge=1)
    club_inactivity_months: int = Field(default=6, ge=1)
    club_inactivity_cron: str = "34 * * * *"
    club_similarity_threshold: float = Field(default=0.3, gt=0, le=1)
    club_suggestion_limit: int = Field(default=5, ge=1)
    poll_min_options: int = Field(default=2, ge=2)
    poll_max_options: int = Field(default=10, ge=2)
    poll_option_max_length: int = Field(default=100, ge=1)
    publication_comment_max_length: int = Field(default=2000, gt=0)
    publication_comment_rate_limit: int = Field(default=10, gt=0)
    publication_retention: timedelta = Field(default=timedelta(days=30), gt=timedelta())
    publication_cleanup_cron: str = "24 3 * * *"
    listing_title_max_length: int = Field(default=100, ge=1)
    listing_description_max_length: int = Field(default=5000, ge=1)
    listing_tags_max: int = Field(default=5, ge=1)
    listing_tag_max_length: int = Field(default=32, ge=1)
    listing_lost_found_place_max_length: int = Field(default=200, ge=1)
    listing_help_location_max_length: int = Field(default=200, ge=1)
    # How long a queue member has to confirm an offered place (appendix 4).
    listing_offer_timeout: timedelta = Field(
        default=timedelta(hours=2), gt=timedelta(0)
    )
    # How long before a group purchase collection deadline participants are
    # reminded; the collection itself is closed by the scheduler.
    listing_purchase_reminder_before: timedelta = Field(
        default=timedelta(hours=24), gt=timedelta(0)
    )
    listing_purchase_price_withdrawal_window: timedelta = Field(
        default=timedelta(hours=24), gt=timedelta(0)
    )
    # Closer to the start than this, places are not offered by queue: they
    # open to everyone and the whole queue is notified at once.
    listing_open_to_all_before: timedelta = Field(
        default=timedelta(hours=1), gt=timedelta(0)
    )
    # A participant cancellation closer to a meeting or event start than this
    # is counted as late (appendix 4: 24 hours).
    listing_late_cancellation_threshold: timedelta = Field(
        default=timedelta(hours=24), gt=timedelta(0)
    )
    listing_cancellation_reason_max_length: int = Field(default=500, ge=1)

    # How many time options a skill lesson offers (specification, 5.1.1).
    lesson_options_min: int = Field(default=2, ge=1)
    lesson_options_max: int = Field(default=3, ge=1)

    # Chat messages (specification, 5.1.1, module 6; Appendix 4).
    chat_message_max_length: int = Field(
        default=4000,
        ge=1,
        description="Longest message text, in characters (Appendix 4).",
    )
    chat_message_limit: int = Field(
        default=60,
        ge=1,
        description="Messages one user may send per chat_message_window.",
    )
    chat_message_window: timedelta = Field(
        default=timedelta(minutes=1),
        gt=timedelta(0),
        description="Rate-limit window of chat messages (Appendix 4: a minute).",
    )
    chat_message_archive_after: timedelta = Field(
        default=timedelta(days=365),
        gt=timedelta(0),
        description=(
            "How long a message stays in the active partition; older rows are"
            " moved to the archive partitions and remain readable."
        ),
    )
    chat_message_archive_batch: int = Field(
        default=500,
        ge=1,
        description="Messages moved to archive partitions per transaction.",
    )
    chat_message_archive_limit: int = Field(
        default=5000,
        ge=1,
        description="Most messages archived in one cleanup run.",
    )
    chat_retention: timedelta = Field(
        default=timedelta(days=365),
        gt=timedelta(0),
        description=(
            "How long an empty chat and its photos are kept after the last"
            " member leaves; a new membership cancels the cleanup."
        ),
    )
    chat_cleanup_batch: int = Field(
        default=50,
        ge=1,
        description="Empty chats selected per cleanup batch.",
    )
    chat_cleanup_limit: int = Field(
        default=1000,
        ge=1,
        description="Most empty chats cleaned in one cleanup run.",
    )
    chat_search_query_max_length: int = Field(
        default=500,
        ge=1,
        description="Longest chat search query, in characters.",
    )
    chat_search_snippet_length: int = Field(
        default=240,
        ge=1,
        description="Longest excerpt around a matched chat message.",
    )
    chat_photo_limit: int = Field(
        default=10,
        ge=1,
        le=10,
        description="Photos in one chat message (Appendix 4: up to 10).",
    )
    chat_message_version_retention: timedelta = Field(
        default=timedelta(days=30),
        gt=timedelta(0),
        description=(
            "How long hidden deleted messages and previous edited versions"
            " are kept for a complaint."
        ),
    )
    chat_message_version_cleanup_batch: int = Field(
        default=100,
        ge=1,
        description="Hidden message versions selected per cleanup batch.",
    )
    chat_message_version_cleanup_limit: int = Field(
        default=1000,
        ge=1,
        description="Most hidden message versions cleaned in one cleanup run.",
    )
    # Ephemeral chat activity (specification, 5.1.1, module 6): typing and the
    # open-chat flag live in Redis only and expire without a heartbeat. The
    # intervals are configuration, not constants of the client or the server.
    chat_typing_ttl: timedelta = Field(
        default=timedelta(seconds=5),
        gt=timedelta(0),
        le=timedelta(minutes=5),
        description=(
            "How long a typing ping keeps the indicator visible; the client"
            " repeats the ping while typing and the server erases the state"
            " without one."
        ),
    )
    chat_presence_ttl: timedelta = Field(
        default=timedelta(seconds=60),
        gt=timedelta(0),
        le=timedelta(hours=1),
        description=(
            "How long an open-chat heartbeat keeps the flag visible; closing"
            " the chat removes it at once and a lost device expires it."
        ),
    )
    chat_presence_heartbeat: timedelta = Field(
        default=timedelta(seconds=15),
        gt=timedelta(0),
        description=(
            "Interval advertised to clients for the open-chat heartbeat; it"
            " must be shorter than chat_presence_ttl so one lost heartbeat"
            " does not hide a live chat."
        ),
    )

    meeting_place_max_length: int = Field(default=200, ge=1)
    return_reminder_before: timedelta = Field(
        default=timedelta(hours=24),
        gt=timedelta(0),
        description="How long before a return deadline to notify its participants.",
    )
    # A loan (specification, 5.1.1, module 4): the author sets the return
    # period, counted from the confirmed handover. The owner may mark "not
    # returned" no earlier than this after the deadline (appendix 4: 3 days);
    # a longer period than the configured maximum is refused on publication.
    loan_period_max_days: int = Field(
        default=90,
        ge=1,
        description="Longest loan period an author may set, in days.",
    )
    loan_not_returned_after: timedelta = Field(
        default=timedelta(days=3),
        ge=timedelta(0),
        description=(
            "How long after a loan return deadline the owner may mark the item"
            " 'not returned' (appendix 4: not earlier than 3 days after it)."
        ),
    )
    meeting_reminder_long: timedelta = Field(
        default=timedelta(hours=24),
        gt=timedelta(0),
        description="First reminder before a scheduled meeting, e.g. 24 hours.",
    )
    booking_reminder_before: timedelta = Field(
        default=timedelta(minutes=15),
        gt=timedelta(0),
        description="Send one resource booking reminder this long before it starts.",
    )
    meeting_reminder_short: timedelta = Field(
        default=timedelta(hours=1),
        gt=timedelta(0),
        description="Last reminder before a scheduled meeting, e.g. 1 hour.",
    )
    # Online QR confirmation (specification, 5.1.1, module 5; Appendix 4):
    # a code may be at most 30 seconds old, while a clock up to 10 seconds
    # ahead is accepted. Both bounds are inclusive.
    qr_online_ttl: timedelta = Field(
        default=timedelta(seconds=30),
        gt=timedelta(0),
        description="Maximum accepted age of an online QR code.",
    )
    qr_clock_skew: timedelta = Field(
        default=timedelta(seconds=10),
        ge=timedelta(0),
        description="Maximum accepted clock skew into the future.",
    )
    affiliation_code_ttl: timedelta = Field(
        default=timedelta(seconds=30),
        gt=timedelta(0),
        description="Maximum accepted age of a personal affiliation code.",
    )
    # Offline QR confirmation (specification, 5.1.1, module 5; Appendix 4):
    # the scanner may deliver a signed code up to 24 hours after it was
    # formed. The lower bound is the interaction's acceptance time and the
    # upper bound is the server receipt time; both bounds are inclusive.
    qr_offline_ttl: timedelta = Field(
        default=timedelta(hours=24),
        gt=timedelta(0),
        description="Maximum accepted age of an offline QR code.",
    )
    # Event attendance (specification, 5.1.1, module 5; Appendix 4): a
    # participant may be marked from 30 minutes before the start until the
    # end, both bounds inclusive. The organiser's and personal codes rotate.
    event_attendance_opens_before: timedelta = Field(
        default=timedelta(minutes=30),
        ge=timedelta(0),
        description="How long before an event starts attendance opens.",
    )
    ride_attendance_margin: timedelta = Field(
        default=timedelta(minutes=30),
        gt=timedelta(0),
        description="How long before and after departure ride check-in is open.",
    )
    event_attendance_code_ttl: timedelta = Field(
        default=timedelta(seconds=30),
        gt=timedelta(0),
        description="How long a rotating attendance code is accepted.",
    )
    confirmation_code_ttl: timedelta = Field(
        default=timedelta(seconds=30),
        gt=timedelta(0),
        description="Lifetime of a six-digit confirmation code.",
    )
    confirmation_code_max_attempts: int = Field(
        default=5,
        ge=1,
        description="Incorrect entries allowed for one interaction's codes.",
    )
    # No-shows (specification, 5.1.1, module 5, items 9-10; Appendix 4).
    # A personal no-show is marked no earlier than 24 hours after the agreed
    # meeting time; an interaction without any mark or confirmation becomes
    # "did not take place" without a no-show after 7 days. An event is judged
    # 24 hours after its end, and its participants may vote that it did not
    # take place during the following 7 days; a third of the registrations,
    # rounded up, is enough to charge the organiser.
    no_show_mark_after: timedelta = Field(
        default=timedelta(hours=24),
        ge=timedelta(0),
        description="How long after the agreed meeting a no-show can be marked.",
    )
    no_show_auto_after: timedelta = Field(
        default=timedelta(days=7),
        gt=timedelta(0),
        description=(
            "How long after the agreed meeting an unmarked interaction becomes"
            " 'did not take place' without a no-show."
        ),
    )
    no_show_reason_max_length: int = Field(
        default=500,
        ge=1,
        description="Longest no-show reason, in characters.",
    )
    no_show_dispute_window: timedelta = Field(
        default=timedelta(days=7),
        gt=timedelta(0),
        description=(
            "How long after a no-show mark the other participant may answer it"
            " with a mutual allegation."
        ),
    )
    # Payment marks of a fixed group purchase share (#54) and the dispute
    # about an unanswered mark (#94). The participant may open the dispute
    # only after the wait, and only within the window counted from the mark.
    payment_dispute_after: timedelta = Field(
        default=timedelta(hours=24),
        ge=timedelta(0),
        description=(
            "How long after a payment mark the organiser may still answer it"
            " before the participant may open a dispute."
        ),
    )
    payment_dispute_window: timedelta = Field(
        default=timedelta(days=7),
        gt=timedelta(0),
        description=("How long after a payment mark its dispute can be opened."),
    )
    dispute_reason_max_length: int = Field(
        default=1000,
        ge=1,
        description="Longest reason for opening or deciding a dispute, in characters.",
    )
    dispute_attachment_limit: int = Field(default=10, ge=1, le=10)
    dispute_target_time: timedelta = Field(
        default=timedelta(hours=24),
        gt=timedelta(0),
        description=(
            "Target time of a dispute decision (appendix 4); the queue marks"
            " a case overdue after it."
        ),
    )
    auto_hide_target_time: timedelta = Field(
        default=timedelta(hours=24), gt=timedelta(0)
    )
    complaint_target_time: timedelta = Field(
        default=timedelta(hours=72), gt=timedelta(0)
    )
    appeal_target_time: timedelta = Field(default=timedelta(hours=72), gt=timedelta(0))
    # Complaints and the weighted hiding (#91, appendix 4). A complainant's
    # weight is scale * (confirmed + prior_confirmed) / (reviewed +
    # prior_reviewed), bounded by the maximum; with the defaults it is
    # 2 * (a + 1) / (n + 2). Before any review the initial weight applies,
    # and the configured run of rejected complaints in a row zeroes it.
    complaint_initial_weight: float = Field(
        default=1.0,
        ge=0,
        description="Weight of a complainant without reviewed complaints.",
    )
    complaint_weight_scale: float = Field(
        default=2.0,
        ge=0,
        description="Factor of the complainant weight formula.",
    )
    complaint_weight_prior_confirmed: float = Field(
        default=1.0,
        ge=0,
        description="Prior confirmed complaints added to the weight numerator.",
    )
    complaint_weight_prior_reviewed: float = Field(
        default=2.0,
        gt=0,
        description="Prior reviewed complaints added to the weight denominator.",
    )
    complaint_weight_max: float = Field(
        default=2.0,
        ge=0,
        description="Upper bound of a complainant weight; the lower bound is 0.",
    )
    complaint_false_streak: int = Field(
        default=3,
        ge=1,
        description="Rejected complaints in a row that zero the weight.",
    )
    complaint_hide_threshold: float = Field(
        default=3.0,
        gt=0,
        description="Sum of complaint weights that hides content until a decision.",
    )
    complaint_limit: int = Field(
        default=20,
        ge=1,
        description="Complaints one user may file per window.",
    )
    complaint_window: timedelta = Field(
        default=timedelta(days=1),
        gt=timedelta(0),
        description="Window of the complaint rate limit.",
    )
    complaint_comment_max_length: int = Field(
        default=1000,
        ge=1,
        description="Longest optional comment of a complaint, in characters.",
    )
    complaint_message_limit: int = Field(
        default=20,
        ge=1,
        description="Most chat messages one complaint may attach.",
    )
    event_no_show_after: timedelta = Field(
        default=timedelta(hours=24),
        ge=timedelta(0),
        description="How long after an event ends its attendance is judged.",
    )
    event_no_show_votes_window: timedelta = Field(
        default=timedelta(days=7),
        gt=timedelta(0),
        description="How long after an event ends participants may vote on it.",
    )
    event_no_show_votes_divisor: int = Field(
        default=3,
        ge=2,
        description=("Registrations per no-show vote of the organiser, rounded up."),
    )
    # Review weights of completed interactions (Appendix 4): a review after
    # an online lesson or help confirmed without a meeting weighs less.
    rating_weight_qr: float = Field(
        default=1.0,
        ge=0,
        le=1,
        description="Weight of a review of a QR-confirmed interaction.",
    )
    rating_weight_no_meeting: float = Field(
        default=0.5,
        ge=0,
        le=1,
        description="Weight of a review of an interaction confirmed without a meeting.",
    )
    rating_prior_c: float = Field(
        default=5.0,
        ge=0,
        description=(
            "Smoothing constant C of the profile rating; it pulls a profile"
            " towards the service-wide mean m."
        ),
    )
    rating_pair_monthly_limit: int = Field(
        default=3,
        ge=1,
        description=(
            "Most completed interactions of one pair in a UTC calendar month"
            " whose reviews enter the rating."
        ),
    )
    # Achievement thresholds (specification, Appendix 4).
    badge_first_step: int = Field(default=1, ge=1)
    badge_generous_hand: int = Field(default=5, ge=1)
    badge_mentor: int = Field(default=10, ge=1)
    badge_lifelong_student: int = Field(default=5, ge=1)
    badge_helping_hand: int = Field(default=10, ge=1)
    badge_organizer: int = Field(default=3, ge=1)
    badge_organizer_attendees: int = Field(default=5, ge=1)
    badge_group_buyer: int = Field(default=3, ge=1)
    badge_ride_sharer: int = Field(default=5, ge=1)
    badge_good_find: int = Field(default=1, ge=1)
    badge_reliable: int = Field(default=20, ge=1)
    # Reviews (specification, 5.1.1, module 5, item 6; appendix 4): one
    # review per participant within the window after the completion; mutual
    # reviews are revealed when both exist or when the window closes.
    review_window: timedelta = Field(
        default=timedelta(days=14),
        gt=timedelta(0),
        description=(
            "How long after a completed interaction a review is accepted and"
            " the mutual reviews stay hidden."
        ),
    )
    review_text_max_length: int = Field(
        default=2000,
        ge=1,
        description="Longest review text or answer, in characters.",
    )
    review_tags_max: int = Field(
        default=10,
        ge=1,
        description="Most ready-made tags of the scenario in one review.",
    )

    # Notification settings (specification, 5.1.1, module 7): the defaults
    # for a user who has not changed them. Quiet hours are wall-clock times
    # of the user's city; the fallback zone is used until the profile has one.
    weekly_digest_weekday: int = Field(default=0, ge=0, le=6)
    weekly_digest_time: time = time(10)
    weekly_digest_event_limit: int = Field(default=5, ge=1)
    weekly_digest_purchase_limit: int = Field(default=5, ge=1)
    weekly_digest_topic_limit: int = Field(default=3, ge=1)
    weekly_digest_web_url: AnyHttpUrl | None = None

    @field_validator("weekly_digest_time")
    @classmethod
    def validate_weekly_digest_time(cls, value: time) -> time:
        if value.tzinfo is not None:
            raise ValueError("Digest time must be a local wall time.")
        return value

    @field_validator("weekly_digest_web_url")
    @classmethod
    def validate_weekly_digest_web_url(
        cls, value: AnyHttpUrl | None
    ) -> AnyHttpUrl | None:
        if value is not None and (
            value.scheme != "https"
            or value.path not in (None, "/")
            or value.query is not None
            or value.fragment is not None
            or value.username is not None
        ):
            raise ValueError("Digest web URL must be an HTTPS origin.")
        return value

    notification_group_window: timedelta = Field(
        default=timedelta(minutes=5),
        gt=timedelta(0),
        description="Grouping window for ordinary notifications (appendix 4).",
    )
    notification_quiet_hours_enabled: bool = Field(
        default=True,
        description="Quiet hours are on by default (specification, appendix 4).",
    )
    notification_quiet_hours_start: time = Field(
        default=time(23, 0),
        description="Start of quiet hours as a wall time in the user's city.",
    )
    notification_quiet_hours_end: time = Field(
        default=time(8, 0),
        description="End of quiet hours as a wall time in the user's city.",
    )
    notification_default_timezone: str = Field(
        default="Europe/Moscow",
        description=(
            "IANA time zone used for quiet hours until the user's city is known."
        ),
    )

    # FCM HTTP v1 (specification, 5.1.1, module 7): Android push. The service
    # account credentials are optional as a group; without them the adapter
    # reports a permanent configuration error and drops no stored notification.
    fcm_project_id: str | None = Field(
        default=None, description="Firebase project ID for FCM HTTP v1 messages."
    )
    fcm_client_email: str | None = Field(
        default=None, description="Service account e-mail used for FCM OAuth."
    )
    fcm_private_key: SecretStr | None = Field(
        default=None, description="Service account private key in PEM form."
    )
    fcm_api_url: str = Field(
        default="https://fcm.googleapis.com",
        description="Base URL of the FCM HTTP v1 API.",
    )
    fcm_timeout: float = Field(
        default=5.0, gt=0, description="Seconds to wait for FCM or its OAuth endpoint."
    )

    fcm_android_priority: Literal["high", "normal"] = Field(
        default="high", description="FCM delivery priority for Android alerts."
    )
    fcm_android_ttl_seconds: int = Field(
        default=300,
        ge=0,
        le=2_419_200,
        description="Maximum lifetime of an Android push in the FCM queue.",
    )

    web_push_vapid_private_key: SecretStr | None = Field(
        default=None, description="Base64url-encoded raw P-256 VAPID private key."
    )
    web_push_vapid_subject: str | None = Field(
        default=None, description="VAPID contact URI (mailto: or https:)."
    )
    web_push_allowed_hosts: frozenset[str] = Field(
        default=frozenset(
            {
                "fcm.googleapis.com",
                "updates.push.services.mozilla.com",
                "*.push.apple.com",
                "*.notify.windows.com",
            }
        ),
        description="Allowed HTTPS push service hosts or *.domain patterns.",
    )
    web_push_timeout: float = Field(default=5, gt=0)
    web_push_ttl_seconds: int = Field(default=300, ge=1, le=2_419_200)

    # Centrifugo (specification, 4.4, 4.6): the API issues JWT tokens signed
    # with the shared HMAC secret and talks to the server API for history and
    # forced unsubscribe. Clients reach only the public transports.
    centrifugo_token_hmac_secret: SecretStr | None = Field(
        default=None,
        description=(
            "Shared with Centrifugo client.token.hmac_secret_key; signs"
            " connection and subscription tokens. Required to issue tokens."
        ),
    )
    centrifugo_api_url: str | None = Field(
        default=None,
        description=(
            "Centrifugo server API endpoint including /api, e.g."
            " http://centrifugo:8000/api. Used by history and forced"
            " unsubscribe; the server API is not exposed to clients."
        ),
    )
    centrifugo_api_key: SecretStr | None = Field(
        default=None,
        description="Value of the Centrifugo X-API-Key header (http_api.key).",
    )
    centrifugo_api_timeout: float = Field(
        default=5.0, gt=0, description="Seconds to wait for the server API."
    )
    centrifugo_connection_token_ttl: timedelta = Field(
        default=timedelta(minutes=5),
        gt=timedelta(0),
        description=(
            "Lifetime of a connection token and the socket it authorizes."
            " After expiry the client reconnects through the connect proxy."
        ),
    )
    centrifugo_subscription_token_ttl: timedelta = Field(
        default=timedelta(minutes=5),
        gt=timedelta(0),
        description=(
            "Lifetime of a channel subscription token; rights are rechecked"
            " when the client refreshes it."
        ),
    )
    centrifugo_history_limit: int = Field(
        default=100,
        ge=1,
        le=300,
        description=(
            "Publications returned by one realtime recovery request; Centrifugo"
            " caps client history at 300 by default."
        ),
    )

    smtp_host: str | None = Field(
        default=None, description="Outgoing mail server; sending fails when empty."
    )
    smtp_port: int = Field(default=587, ge=1, le=65535)
    smtp_security: SmtpSecurity = Field(
        default="starttls",
        description="'starttls' upgrades a plain connection, 'tls' is implicit TLS.",
    )
    smtp_username: str | None = None
    smtp_password: SecretStr | None = None
    smtp_timeout: float = Field(default=30.0, gt=0, description="Seconds.")
    mail_from: str = Field(
        default="Campus <noreply@campus.localhost>",
        description="Sender of outgoing mail, 'Name <address>'.",
    )

    sentry_dsn: SecretStr | None = Field(
        default=None, description="Error reporting is disabled when empty."
    )
    sentry_traces_sample_rate: float = Field(default=0.0, ge=0.0, le=1.0)

    @field_validator("client_min_versions")
    @classmethod
    def _check_versions(
        cls, value: dict[ClientPlatform, str]
    ) -> dict[ClientPlatform, str]:
        for platform, version in value.items():
            try:
                Version(version)
            except InvalidVersion as error:
                msg = f"{platform}: {version!r} is not a version"
                raise ValueError(msg) from error
        return value

    @model_validator(mode="after")
    def _check_poll_option_limits(self) -> Self:
        if self.poll_min_options > self.poll_max_options:
            msg = "poll_min_options exceeds poll_max_options"
            raise ValueError(msg)
        return self

    @model_validator(mode="after")
    def _check_page_sizes(self) -> Self:
        if self.page_size_default > self.page_size_max:
            msg = "page_size_default exceeds page_size_max"
            raise ValueError(msg)
        return self

    @model_validator(mode="after")
    def _check_meeting_reminders(self) -> Self:
        if self.meeting_reminder_long <= self.meeting_reminder_short:
            msg = "meeting_reminder_long must be longer than meeting_reminder_short"
            raise ValueError(msg)
        return self

    @model_validator(mode="after")
    def _check_no_show_windows(self) -> Self:
        if self.no_show_auto_after <= self.no_show_mark_after:
            msg = "no_show_auto_after must exceed no_show_mark_after"
            raise ValueError(msg)
        if self.ride_attendance_margin > self.event_no_show_after:
            msg = "ride_attendance_margin must not exceed event_no_show_after"
            raise ValueError(msg)
        if self.event_no_show_votes_window <= self.event_no_show_after:
            msg = "event_no_show_votes_window must exceed event_no_show_after"
            raise ValueError(msg)
        return self

    @model_validator(mode="after")
    def _check_lesson_options(self) -> Self:
        if self.lesson_options_min > self.lesson_options_max:
            msg = "lesson_options_min exceeds lesson_options_max"
            raise ValueError(msg)
        return self

    @model_validator(mode="after")
    def _check_chat_presence(self) -> Self:
        if self.chat_presence_heartbeat >= self.chat_presence_ttl:
            msg = "chat_presence_heartbeat must be shorter than chat_presence_ttl"
            raise ValueError(msg)
        return self

    @model_validator(mode="after")
    def _check_quiet_hours(self) -> Self:
        if self.notification_quiet_hours_start == self.notification_quiet_hours_end:
            msg = "notification quiet hours must not be empty"
            raise ValueError(msg)
        return self

    @field_validator("notification_quiet_hours_start", "notification_quiet_hours_end")
    @classmethod
    def _check_wall_time(cls, value: time) -> time:
        if value.tzinfo is not None:
            msg = "notification quiet hours must be wall times without an offset"
            raise ValueError(msg)
        return value

    @field_validator("notification_default_timezone", "dashboard_timezone")
    @classmethod
    def _check_default_timezone(cls, value: str) -> str:
        try:
            ZoneInfo(value)
        except ZoneInfoNotFoundError:
            msg = f"{value!r} is not an IANA time zone"
            raise ValueError(msg) from None
        return value

    @model_validator(mode="after")
    def _check_fcm_credentials(self) -> Self:
        configured = (
            bool(self.fcm_project_id),
            bool(self.fcm_client_email),
            self.fcm_private_key is not None
            and bool(self.fcm_private_key.get_secret_value()),
        )
        if any(configured) and not all(configured):
            msg = (
                "fcm_project_id, fcm_client_email and fcm_private_key are"
                " required together"
            )
            raise ValueError(msg)
        return self

    def client_min_version(self, platform: ClientPlatform) -> Version | None:
        """Oldest supported version of ``platform``, if one is configured."""
        version = self.client_min_versions.get(platform)
        return None if version is None else Version(version)

    @field_validator("database_url", mode="before")
    @classmethod
    def _use_asyncpg_driver(cls, value: object) -> object:
        if not isinstance(value, str):
            return value
        try:
            url = make_url(value)
        except ArgumentError as error:
            msg = "not a database URL"
            raise ValueError(msg) from error
        if url.get_backend_name() not in {"postgresql", "postgres"}:
            msg = "not a PostgreSQL URL"
            raise ValueError(msg)
        return url.set(drivername="postgresql+asyncpg").render_as_string(
            hide_password=False
        )


@lru_cache
def get_settings() -> Settings:
    """Return the process-wide settings, read once on first use."""
    return Settings()
