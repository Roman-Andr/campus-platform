"""Public interface of the identity module."""

from campus.modules.identity.affiliations import (
    AFFILIATION_CHANGED,
    MANUAL_REVOCATION,
    Affiliation,
    AffiliationState,
    AreaKind,
    ConfirmationChannel,
    confirm_affiliation,
    confirmed_area_filters,
    confirmed_areas,
    current_affiliation,
    lock_affiliation_user,
    require_confirmable,
    restore_affiliation,
    revoke_affiliation,
    revoke_user_affiliations,
    user_affiliations,
)
from campus.modules.identity.annual_status import register_annual_status_tasks
from campus.modules.identity.anonymization import erase_identity
from campus.modules.identity.api import router
from campus.modules.identity.bootstrap import FirstAdminInput, create_first_admin
from campus.modules.identity.consent_events import (
    ConsentChange,
    consent_consumers,
    replay_consent_events,
)
from campus.modules.identity.consent_seed import seed_documents
from campus.modules.identity.consents import (
    ConsentDecision,
    DocumentKind,
    DocumentVersion,
    ai_provider_allowed,
    ai_provider_granted,
    check_consents,
    cross_border_allowed,
    lock_consent_state,
    publish_document,
)
from campus.modules.identity.consents import router as consent_router
from campus.modules.identity.emails import notify_account_security
from campus.modules.identity.emails import router as email_router
from campus.modules.identity.export import export_addresses
from campus.modules.identity.models import (
    Block,
    HiddenSkillMatch,
    NameChange,
    RecoveryCode,
    RefreshToken,
    SecondFactor,
    Session,
    SignInActivity,
    SignInCode,
    SkillKind,
    SkillTag,
    TelegramLink,
    User,
    UserEmail,
    UserSkill,
)
from campus.modules.identity.official_lists import (
    EXPIRE as EXPIRE_OFFICIAL_LIST,
)
from campus.modules.identity.official_lists import (
    PROCESS as PROCESS_OFFICIAL_LIST,
)
from campus.modules.identity.official_lists import (
    ListFailure,
    ListStatus,
    OfficialListUpload,
    RowFailure,
    audit_official_list,
    lock_official_lists,
    locked_upload,
)
from campus.modules.identity.privacy import (
    blocked_between,
    contact_block_exists,
    serialize_contact_pair,
)
from campus.modules.identity.profile import (
    AccountKind,
    AreaProfileOutput,
    DetailsPolicy,
    ProfiledUser,
    area_profile_output,
    load_profile_places,
    privacy_router,
)
from campus.modules.identity.profile import router as profile_router
from campus.modules.identity.recovery import recover_login_email
from campus.modules.identity.registration_guard import (
    InheritedNoShow,
    NoShowSnapshot,
    purge_registration_guards,
    retain_registration_guard,
)
from campus.modules.identity.restrictions import (
    BLOCK_ACTION,
    AccountBlock,
    AccountBlockInfo,
    AdminUserBlock,
    active_account_block_exists,
    active_block,
    admin_user_blocks,
    check_account_access,
    live_session,
    lock_account_access,
)
from campus.modules.identity.retention import delete_expired_credentials
from campus.modules.identity.role_management import (
    INACTIVE_ACCOUNT_TYPES,
    LAST_ADMINISTRATOR,
    ROLE_ALREADY_ASSIGNED,
    ROLE_ASSIGNMENT_NOT_FOUND,
    RemovedRole,
    assign_role,
    revoke_role,
    revoke_user_roles,
    user_role_assignments,
)
from campus.modules.identity.roles import (
    FORBIDDEN,
    PermissionContext,
    Permissions,
    Role,
    RoleAssignment,
    admin_router,
    require_roles,
    user_roles,
)
from campus.modules.identity.second_factor import (
    admin_router as second_factor_admin_router,
)
from campus.modules.identity.second_factor import router as second_factor_router
from campus.modules.identity.session_events import (
    SessionsRevoked,
    replay_session_events,
    session_consumers,
)
from campus.modules.identity.sessions import revoke_user_sessions
from campus.modules.identity.sessions import router as sessions_router
from campus.modules.identity.skill_seed import seed_skill_tags
from campus.modules.identity.skills import SkillsOutput, SkillTagOutput, user_skills
from campus.modules.identity.skills import router as skills_router
from campus.modules.identity.telegram_bot import bot_enabled, disconnect_bot
from campus.modules.identity.telegram_bot_api import router as telegram_bot_router
from campus.modules.identity.telegram_updates import (
    poll_updates,
    telegram_webhook_router,
)
from campus.modules.identity.user_directory import (
    AdminIdentityProfile,
    AdminUserFilters,
    AdminUserSummary,
    admin_identity_profile,
    search_admin_users,
)

__all__ = [
    "AFFILIATION_CHANGED",
    "BLOCK_ACTION",
    "EXPIRE_OFFICIAL_LIST",
    "FORBIDDEN",
    "INACTIVE_ACCOUNT_TYPES",
    "LAST_ADMINISTRATOR",
    "MANUAL_REVOCATION",
    "PROCESS_OFFICIAL_LIST",
    "ROLE_ALREADY_ASSIGNED",
    "ROLE_ASSIGNMENT_NOT_FOUND",
    "AccountBlock",
    "AccountBlockInfo",
    "AccountKind",
    "AdminIdentityProfile",
    "AdminUserBlock",
    "AdminUserFilters",
    "AdminUserSummary",
    "Affiliation",
    "AffiliationState",
    "AreaKind",
    "AreaProfileOutput",
    "Block",
    "ConfirmationChannel",
    "ConsentChange",
    "ConsentDecision",
    "DetailsPolicy",
    "DocumentKind",
    "DocumentVersion",
    "FirstAdminInput",
    "HiddenSkillMatch",
    "InheritedNoShow",
    "ListFailure",
    "ListStatus",
    "NameChange",
    "NoShowSnapshot",
    "OfficialListUpload",
    "PermissionContext",
    "Permissions",
    "ProfiledUser",
    "RecoveryCode",
    "RefreshToken",
    "RemovedRole",
    "Role",
    "RoleAssignment",
    "RowFailure",
    "SecondFactor",
    "Session",
    "SessionsRevoked",
    "SignInActivity",
    "SignInCode",
    "SkillKind",
    "SkillTag",
    "SkillTagOutput",
    "SkillsOutput",
    "TelegramLink",
    "User",
    "UserEmail",
    "UserSkill",
    "active_account_block_exists",
    "active_block",
    "admin_identity_profile",
    "admin_router",
    "admin_user_blocks",
    "ai_provider_allowed",
    "ai_provider_granted",
    "area_profile_output",
    "assign_role",
    "audit_official_list",
    "blocked_between",
    "bot_enabled",
    "check_account_access",
    "check_consents",
    "confirm_affiliation",
    "confirmed_area_filters",
    "confirmed_areas",
    "consent_consumers",
    "consent_router",
    "contact_block_exists",
    "create_first_admin",
    "cross_border_allowed",
    "current_affiliation",
    "delete_expired_credentials",
    "disconnect_bot",
    "email_router",
    "erase_identity",
    "export_addresses",
    "live_session",
    "load_profile_places",
    "lock_account_access",
    "lock_affiliation_user",
    "lock_consent_state",
    "lock_official_lists",
    "locked_upload",
    "notify_account_security",
    "poll_updates",
    "privacy_router",
    "profile_router",
    "publish_document",
    "purge_registration_guards",
    "recover_login_email",
    "register_annual_status_tasks",
    "replay_consent_events",
    "replay_session_events",
    "require_confirmable",
    "require_roles",
    "restore_affiliation",
    "retain_registration_guard",
    "revoke_affiliation",
    "revoke_role",
    "revoke_user_affiliations",
    "revoke_user_roles",
    "revoke_user_sessions",
    "router",
    "search_admin_users",
    "second_factor_admin_router",
    "second_factor_router",
    "seed_documents",
    "seed_skill_tags",
    "serialize_contact_pair",
    "session_consumers",
    "sessions_router",
    "skills_router",
    "telegram_bot_router",
    "telegram_webhook_router",
    "user_affiliations",
    "user_role_assignments",
    "user_roles",
    "user_skills",
]
