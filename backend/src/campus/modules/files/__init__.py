"""Private reusable files and photo upload API."""

from campus.modules.files.api import PhotoOutput, require_author, router
from campus.modules.files.archives import (
    delete_data_archive,
    reserve_data_archive,
    sign_data_archive,
    store_data_archive,
)
from campus.modules.files.models import ASSISTANT_PHOTO, CHAT_DOCUMENT, CHAT_VOICE, File
from campus.modules.files.profile import ProfilePhoto, profile_photo, profile_photos
from campus.modules.files.profile import router as profile_router
from campus.modules.files.service import (
    delete_photo_variants,
    expire_later,
    locked_file,
    ordered_listing_photos,
    replace_listing_photos,
)

__all__ = [
    "ASSISTANT_PHOTO",
    "CHAT_DOCUMENT",
    "CHAT_VOICE",
    "File",
    "PhotoOutput",
    "ProfilePhoto",
    "delete_data_archive",
    "delete_photo_variants",
    "expire_later",
    "locked_file",
    "ordered_listing_photos",
    "profile_photo",
    "profile_photos",
    "profile_router",
    "replace_listing_photos",
    "require_author",
    "reserve_data_archive",
    "router",
    "sign_data_archive",
    "store_data_archive",
]
