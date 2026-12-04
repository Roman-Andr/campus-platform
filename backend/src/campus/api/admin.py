"""Panel features attach their routers here to inherit the role check."""

from campus.modules import (
    administration,
    ai,
    communities,
    listings,
    moderation,
    profiles,
)
from campus.modules.forum import admin_router as forum_admin_router
from campus.modules.identity import admin_router, second_factor_admin_router
from campus.modules.reference import admin_router as reference_admin_router

router = admin_router()
router.include_router(administration.audit_router)
router.include_router(administration.dashboard_router)
router.include_router(ai.admin_router)
router.include_router(administration.recovery_router)
router.include_router(administration.roles_router)
router.include_router(administration.reference_data_router)
router.include_router(second_factor_admin_router)
router.include_router(moderation.admin_router)
router.include_router(moderation.disputes_admin_router)
router.include_router(moderation.complaints_admin_router)
router.include_router(profiles.affiliation_admin_router)
router.include_router(profiles.official_list_admin_router)
router.include_router(moderation.appeals_admin_router)
router.include_router(moderation.sanctions_admin_router)
router.include_router(moderation.conversation_admin_router)
router.include_router(listings.publication_admin_router)
router.include_router(communities.admin_router)
router.include_router(forum_admin_router)
router.include_router(reference_admin_router)

user_directory_router = admin_router()
user_directory_router.include_router(administration.users_router)
