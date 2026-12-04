"""Shared input validation and publication removal."""

from typing import Annotated

from fastapi import Depends, Request

from campus.core import clock
from campus.core.config import Settings
from campus.core.web import ProblemError
from campus.modules.publications.models import PostStatus, Publication
from campus.modules.publications.tagging import CONFLICT


def request_settings(request: Request) -> Settings:
    return request.app.state.settings  # type: ignore[no-any-return]


CommunitySettings = Annotated[Settings, Depends(request_settings)]


def clean(value: str, limit: int, *, required: bool = False) -> str:
    value = value.strip()
    if (required and not value) or len(value) > limit or "\x00" in value:
        raise ProblemError(CONFLICT)
    return value


def mark_deleted(post: Publication) -> None:
    if post.status == PostStatus.DELETED:
        raise ProblemError(CONFLICT)
    post.status = PostStatus.DELETED
    post.hide_source = None
    post.deleted_at = clock.now()
    post.pinned_until = None
    post.moderation_decision_id = None
