"""Live source checks shared by retrieval and reindexing."""

from typing import Any

from sqlalchemy import ColumnElement, Select, Subquery, Text, and_, cast, func, select

from campus.modules.identity import ai_provider_granted
from campus.modules.publications import PostStatus, Publication, PublicationComment
from campus.modules.reference.models import (
    ReferenceDocument,
    ReferenceFragment,
    ReferenceUpload,
)


def current_upload() -> Subquery:
    return (
        select(
            ReferenceUpload.id,
            ReferenceUpload.document_id,
            ReferenceUpload.title,
            ReferenceUpload.uploader_id,
            ReferenceUpload.version,
        )
        .join(
            ReferenceDocument,
            and_(
                ReferenceDocument.id == ReferenceUpload.document_id,
                ReferenceDocument.current_version == ReferenceUpload.version,
            ),
        )
        .where(~ReferenceDocument.deleted)
        .subquery()
    )


def solved_topics() -> Subquery:
    """Use the exact current pair and text to prevent stale fragment reads."""
    return (
        select(
            Publication.id,
            Publication.title,
            Publication.body,
            Publication.forum_section_id,
            Publication.author_id.label("question_author"),
            PublicationComment.author_id.label("answer_author"),
            PublicationComment.body.label("answer"),
            func.md5(
                cast(
                    func.jsonb_build_array(
                        Publication.title,
                        Publication.body,
                        PublicationComment.id,
                        PublicationComment.body,
                    ),
                    Text,
                )
            ).label("digest"),
        )
        .join(
            PublicationComment,
            and_(
                PublicationComment.id == Publication.accepted_comment_id,
                PublicationComment.publication_id == Publication.id,
            ),
        )
        .where(
            Publication.forum_section_id.is_not(None),
            Publication.solved,
            Publication.status == PostStatus.PUBLISHED,
            PublicationComment.status == PostStatus.PUBLISHED,
            PublicationComment.parent_id.is_(None),
        )
        .subquery()
    )


def upload_matches(uploads: Subquery) -> ColumnElement[bool]:
    return uploads.c.id == ReferenceFragment.upload_id


def topic_matches(topics: Subquery) -> ColumnElement[bool]:
    return and_(
        topics.c.id == ReferenceFragment.topic_id,
        topics.c.digest == ReferenceFragment.topic_digest,
    )


def topic_authors_granted(topics: Subquery) -> ColumnElement[bool]:
    return and_(
        ai_provider_granted(topics.c.question_author),
        ai_provider_granted(topics.c.answer_author),
    )


def join_live_sources[Q: Select[Any]](
    query: Q, uploads: Subquery, topics: Subquery
) -> Q:
    return query.outerjoin(uploads, upload_matches(uploads)).outerjoin(
        topics, topic_matches(topics)
    )
