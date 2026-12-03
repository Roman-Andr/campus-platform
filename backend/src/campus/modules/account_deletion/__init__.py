"""Account deletion policy, API and scheduled worker."""

from campus.modules.account_deletion.api import router
from campus.modules.account_deletion.service import anonymize_due_accounts
from campus.modules.account_deletion.tasks import (
    ACCOUNT_DELETION_TASK,
    register_deletion_task,
)

__all__ = [
    "ACCOUNT_DELETION_TASK",
    "anonymize_due_accounts",
    "register_deletion_task",
    "router",
]
