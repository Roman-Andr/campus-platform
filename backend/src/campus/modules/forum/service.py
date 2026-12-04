"""Forum-specific actions in the role matrix."""

from campus.modules.identity import PermissionContext, Role
from campus.modules.publications import ForumSection


def can_write(actor: PermissionContext) -> bool:
    return actor.account_type in ("student", "employee")


def moderator(actor: PermissionContext) -> bool:
    return any(role.role == Role.MODERATOR for role in actor.roles)


def headman(actor: PermissionContext, section: ForumSection) -> bool:
    return any(
        role.role == Role.HEADMAN
        and role.dormitory_id == section.dormitory_id
        and role.faculty_id == section.faculty_id
        for role in actor.roles
    )
