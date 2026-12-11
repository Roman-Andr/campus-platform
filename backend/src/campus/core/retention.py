"""Retention inventory and bounded database deletion (specification, 5.3.2)."""

from collections.abc import Container
from dataclasses import dataclass
from datetime import timedelta
from typing import Any

from sqlalchemy import ColumnElement, delete, select, tuple_
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from campus.core.config import DASHBOARD_MAU_DAYS, Settings
from campus.core.db import Base


@dataclass(frozen=True)
class RetentionPolicy:
    data: str
    owner: str
    setting: str
    entrypoint: str
    cleanup: str | None = None
    status: str = "external"


POLICIES = (
    RetentionPolicy(
        "idempotency_keys",
        "core (#26/#29)",
        "idempotency_key_ttl",
        "campus.core.idempotency.delete_expired_idempotency_keys",
        "idempotency",
    ),
    RetentionPolicy(
        "processed_outbox",
        "core (#29)",
        "outbox_retention",
        "campus.core.outbox.delete_finished_messages",
        "outbox",
    ),
    RetentionPolicy(
        "finished_deadlines",
        "core (#29)",
        "deadline_retention",
        "campus.core.deadlines.delete_finished_deadlines",
        "deadlines",
    ),
    RetentionPolicy(
        "archived_listings_and_photos",
        "listings/files (#297)",
        "listing_archive_retention",
        "campus.modules.listings.retention.purge_archived_listings",
        "listings",
    ),
    RetentionPolicy(
        "moderation_audit",
        "administration (#89/#107)",
        "audit_retention",
        "campus.modules.administration.purge_audit_records",
        "audit",
    ),
    RetentionPolicy(
        "hidden_message_versions",
        "chat (#81/#298)",
        "chat_message_version_retention",
        "campus.modules.chat.retention.cleanup_message_versions",
        "chat_message_versions",
    ),
    RetentionPolicy(
        "empty_chats_and_photos",
        "chat (#298)",
        "chat_retention",
        "campus.modules.chat.retention.purge_empty_chats",
        "chat_retention",
    ),
    RetentionPolicy(
        "archived_messages",
        "chat (#298), move only",
        "chat_message_archive_after",
        "campus.modules.chat.retention.archive_messages",
        "chat_messages",
    ),
    RetentionPolicy(
        "exports",
        "data_exports (#79)",
        "data_export_ttl",
        "campus.data_exports.process_due / CAMPUS_DATA_EXPORT_CRON",
    ),
    RetentionPolicy(
        "registration_guards",
        "identity/account_deletion (#213/#76)",
        "registration_guard_retention",
        "campus.accounts.anonymize_due / CAMPUS_ACCOUNT_DELETION_CRON",
    ),
    RetentionPolicy(
        "inactive_alumni",
        "account_deletion (#76)",
        "inactive_account_retention",
        "campus.accounts.anonymize_due / CAMPUS_ACCOUNT_DELETION_CRON",
    ),
    RetentionPolicy(
        "hidden_publications_and_comments",
        "communities (#141/#144)",
        "publication_retention",
        "campus.publications.purge / CAMPUS_PUBLICATION_CLEANUP_CRON",
    ),
    RetentionPolicy(
        "expired_sign_in_codes",
        "identity (#193)",
        "sign_in_code_retention",
        "campus.modules.identity.retention.delete_expired_credentials",
        "identity",
    ),
    RetentionPolicy(
        "finished_sessions",
        "identity (#193)",
        "session_retention",
        "campus.modules.identity.retention.delete_expired_credentials",
        "identity",
    ),
    RetentionPolicy(
        "used_refresh_tokens",
        "identity (#193)",
        "refresh_token_reuse_window",
        "campus.modules.identity.retention.delete_expired_credentials",
        "identity",
    ),
    RetentionPolicy(
        "assistant_history",
        "ai (#113)",
        "assistant_history_retention",
        "campus.modules.ai.assistant.purge_assistant_history",
        "assistant_history",
    ),
    RetentionPolicy(
        "telegram_launch_replay_guards",
        "identity (#154)",
        "telegram_init_data_max_age",
        "campus.modules.identity.retention.delete_expired_telegram_launches",
        "telegram",
    ),
    RetentionPolicy(
        "telegram_link_challenges",
        "identity (#154)",
        "telegram_bot_link_ttl",
        "campus.modules.identity.retention.delete_expired_telegram_launches",
        "telegram",
    ),
    RetentionPolicy(
        "telegram_update_receipts",
        "identity (#154)",
        "telegram_bot_update_retention",
        "campus.modules.identity.retention.delete_expired_telegram_launches",
        "telegram",
    ),
    RetentionPolicy(
        "sign_in_activity",
        "identity/dashboard (#139)",
        "dashboard_max_days",
        "campus.modules.identity.retention.delete_old_sign_in_activity",
        "sign_in_activity",
    ),
    RetentionPolicy(
        "application_logs",
        "operations (#107)",
        "log_retention",
        "campus.core.log_files.prune_log_files",
        "application_logs",
    ),
    RetentionPolicy(
        "error_events",
        "operations (#103)",
        "GLITCHTIP_EVENT_RETENTION_DAYS (default 30)",
        "GlitchTip maintain_partitions / infra/glitchtip/check.sh (#103/PR #650)",
        status="external_unverified",
    ),
)


def retention_inventory(
    settings: Settings, registered: Container[str]
) -> list[dict[str, Any]]:
    inventory = []
    for policy in POLICIES:
        status = policy.status if policy.cleanup is None else "registered"
        if policy.cleanup is not None and policy.cleanup not in registered:
            status = "missing"
        if policy.data == "application_logs" and settings.log_directory is None:
            status = "not_configured"
        duration = getattr(settings, policy.setting, None)
        if policy.data == "sign_in_activity":
            duration = timedelta(days=settings.dashboard_max_days + DASHBOARD_MAU_DAYS)
        if policy.data == "error_events":
            duration = timedelta(days=30)
        inventory.append(
            {
                "data": policy.data,
                "owner": policy.owner,
                "setting": policy.setting,
                "retention_seconds": (
                    duration.total_seconds() if duration is not None else None
                ),
                "entrypoint": policy.entrypoint,
                "status": status,
            }
        )
    return inventory


async def delete_batch(
    session: AsyncSession,
    model: type[Base],
    condition: ColumnElement[bool],
    *,
    limit: int,
) -> int:
    primary_key = tuple(model.__table__.primary_key)
    due = (
        select(*primary_key)
        .where(condition)
        .order_by(*primary_key)
        .limit(limit)
        .with_for_update(skip_locked=True)
    )
    deleted = await session.execute(
        delete(model)
        .where(tuple_(*primary_key).in_(due))
        .returning(*primary_key)
        .execution_options(synchronize_session=False)
    )
    return len(deleted.all())


async def delete_batches(
    sessions: async_sessionmaker[AsyncSession],
    settings: Settings,
    model: type[Base],
    condition: ColumnElement[bool],
) -> int:
    total = 0
    for _ in range(settings.cleanup_max_batches):
        async with sessions() as session, session.begin():
            deleted = await delete_batch(
                session, model, condition, limit=settings.cleanup_batch_size
            )
        total += deleted
        if deleted < settings.cleanup_batch_size:
            break
    return total
