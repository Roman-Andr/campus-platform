"""Moderation: complaints and weighted hiding, disputes, sanctions.

Public interface of the module. Other modules import only this package,
never its submodules (enforced by import-linter).
"""

from campus.modules.moderation.api import admin_router, router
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
from campus.modules.moderation.sanctions_api import (
    admin_router as sanctions_admin_router,
)
from campus.modules.moderation.sanctions_api import router as sanctions_router
from campus.modules.moderation.targets import (
    ComplaintTarget,
    TargetInfo,
    register_target,
)

__all__ = [
    "DISPUTE_ACTIONS_BY_KIND",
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
    "DisputeKind",
    "DisputeStatus",
    "HideSource",
    "ReporterStanding",
    "TargetInfo",
    "admin_router",
    "appeals_admin_router",
    "appeals_router",
    "complaints_admin_router",
    "complaints_router",
    "decide_case",
    "disputes_admin_router",
    "disputes_router",
    "file_complaint",
    "register_target",
    "reporter_weight",
    "router",
    "sanctions_admin_router",
    "sanctions_router",
]
