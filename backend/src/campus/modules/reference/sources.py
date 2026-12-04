"""Live source checks shared by retrieval and reindexing."""

from sqlalchemy import Subquery, Text, and_, cast, func, select

from campus.modules.publications import PostStatus, Publication, PublicationComment
from campus.modules.reference.models import ReferenceDocument, ReferenceUpload


def current_upload() -> Subquery:
    return (
        select(
            ReferenceUpload.id,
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
