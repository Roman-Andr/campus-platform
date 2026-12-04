"""Administration: dictionaries, roles, dashboards and the action journal.

Public interface of the module. Other modules import only this package,
never its submodules (enforced by import-linter). Modules record their
administrative actions with :mod:`campus.core.audit`.
"""

from campus.modules.administration.audit import (
    AuditRecordOut,
    purge_audit_records,
)
from campus.modules.administration.audit import router as audit_router
from campus.modules.administration.dashboard import router as dashboard_router
from campus.modules.administration.recovery import router as recovery_router
from campus.modules.administration.reference_data import router as reference_data_router
from campus.modules.administration.roles import (
    RoleAssignmentOut,
)
from campus.modules.administration.roles import (
    router as roles_router,
)
from campus.modules.administration.users import router as users_router

__all__ = [
    "AuditRecordOut",
    "RoleAssignmentOut",
    "audit_router",
    "dashboard_router",
    "purge_audit_records",
    "recovery_router",
    "reference_data_router",
    "roles_router",
    "users_router",
]
