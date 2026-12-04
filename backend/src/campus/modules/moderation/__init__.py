"""Moderation: complaints and weighted hiding, disputes, sanctions.

Public interface of the module. Other modules import only this package,
never its submodules (enforced by import-linter).
"""

from campus.modules.moderation.api import admin_router, router
from campus.modules.moderation.appeals import Appeal
from campus.modules.moderation.appeals_api import admin_router as appeals_admin_router
from campus.modules.moderation.appeals_api import router as appeals_router
from campus.modules.moderation.complaints import (
    CaseDecision,
    decide_case,
    file_complaint,
    reporter_weight,
)
from campus.modules.moderation.complaints_api import (
    complaints_admin_router,
    complaints_router,
)
from campus.modules.moderation.conversation_api import (
    router as conversation_admin_router,
)
from campus.modules.moderation.dispute_attachments import (
    DisputeAttachmentsInput,
    attach_dispute_photos,
)
from campus.modules.moderation.disputes import normalize_reason
from campus.modules.moderation.disputes_api import (
    disputes_admin_router,
    disputes_router,
)
from campus.modules.moderation.models import (
    DISPUTE_ACTIONS_BY_KIND,
    Complaint,
    ComplaintCase,
    ComplaintCaseStatus,
    ComplaintReason,
    ComplaintStatus,
    ComplaintTargetType,
    Dispute,
    DisputeAction,
    DisputeKind,
    DisputeStatus,
    HideSource,
    ReporterStanding,
)
from campus.modules.moderation.sanctions import CONTENT_REMOVE_ACTION
from campus.modules.moderation.sanctions_api import (
    HideInput,
)
from campus.modules.moderation.sanctions_api import (
    admin_router as sanctions_admin_router,
)
from campus.modules.moderation.sanctions_api import router as sanctions_router
from campus.modules.moderation.targets import (
    ComplaintTarget,
    TargetInfo,
    register_target,
)
from campus.modules.moderation.user_history import (
    AdminUserComplaintCase,
    admin_user_complaint_cases,
)

__all__ = [
    "CONTENT_REMOVE_ACTION",
    "DISPUTE_ACTIONS_BY_KIND",
    "AdminUserComplaintCase",
    "Appeal",
    "CaseDecision",
    "Complaint",
    "ComplaintCase",
    "ComplaintCaseStatus",
    "ComplaintReason",
    "ComplaintStatus",
    "ComplaintTarget",
    "ComplaintTargetType",
    "Dispute",
    "DisputeAction",
    "DisputeAttachmentsInput",
    "DisputeKind",
    "DisputeStatus",
    "HideInput",
    "HideSource",
    "ReporterStanding",
    "TargetInfo",
    "admin_router",
    "admin_user_complaint_cases",
    "appeals_admin_router",
    "appeals_router",
    "attach_dispute_photos",
    "complaints_admin_router",
    "complaints_router",
    "conversation_admin_router",
    "decide_case",
    "disputes_admin_router",
    "disputes_router",
    "file_complaint",
    "normalize_reason",
    "register_target",
    "reporter_weight",
    "router",
    "sanctions_admin_router",
    "sanctions_router",
]
