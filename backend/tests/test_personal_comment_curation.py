"""Private synthetic acceptance for personal-page comment curation."""

from uuid import UUID, uuid4

from sqlalchemy import select, update

from campus.core.audit import AuditRecord
from campus.modules.identity import User
from campus.modules.publications import PublicationComment
from tests.test_community_pages import PAGES, club, post
from tests.test_complaints import call
from tests.test_disputes import administrator
from tests.test_listings import auth, borrower, owner, places
from tests.test_personal_pages import personal
from tests.test_profile import Account
from tests.test_qr import user_id

__all__ = ["administrator", "auth", "borrower", "owner", "places"]


async def _assert_single_curation_audit(
    owner: Account, comment_id: UUID, original_body: str
) -> None:
    db = owner.auth.db
    comment = await db.get_one(PublicationComment, comment_id, populate_existing=True)
    assert comment.body == original_body
    assert comment.moderation_decision_id is None
    audit = list(
        await db.scalars(
            select(AuditRecord).where(
                AuditRecord.action == "community.comment.hide",
                AuditRecord.object_id == comment_id,
            )
        )
    )
    assert len(audit) == 1
    assert audit[0].before == {"status": "published"}
    assert audit[0].after == {"status": "hidden", "hide_source": "editor"}


async def test_personal_owner_hides_comment_once_and_revokes_cached_quotes(
    owner: Account, borrower: Account, administrator: Account
) -> None:
    page = await personal(owner)
    publication = (await post(owner, page))["id"]
    thread = f"{PAGES}/{page}/posts/{publication}/comments"
    original = {"body": "Synthetic hidden parent"}
    original_key = str(uuid4())
    created = await call(borrower, "POST", thread, original, key=original_key)
    assert created.status_code == 201, created.text
    target = created.json()
    assert target["can_hide"] is False
    root_id = target["id"]
    hide = f"{thread}/{root_id}/hide"

    for outsider in (borrower, administrator):
        denied = await call(outsider, "PUT", hide)
        assert denied.status_code == 403, denied.text

    owner_rows = await call(owner, "GET", thread)
    assert owner_rows.status_code == 200, owner_rows.text
    assert owner_rows.json()["items"][0]["can_hide"] is True
    reply_data = {"body": "Synthetic visible reply", "parent_id": root_id}
    reply_key = str(uuid4())
    reply = await call(owner, "POST", thread, reply_data, key=reply_key)
    assert reply.status_code == 201, reply.text
    assert reply.json()["can_hide"] is True
    assert reply.json()["quote"] == original["body"]
    reply_id = reply.json()["id"]
    # No-op body edit keeps replay sensitive only to the loss of parent quote.
    edit_key = str(uuid4())
    edited = await call(
        owner, "PUT", f"{thread}/{reply_id}", {"body": reply_data["body"]}, key=edit_key
    )
    assert edited.status_code == 200, edited.text
    assert edited.json()["can_hide"] is True

    key = str(uuid4())
    for _ in range(2):
        result = await call(owner, "PUT", hide, key=key)
        assert result.status_code == 204, result.text
        assert not result.content
        assert result.headers["cache-control"] == "private, no-store"

    own_page = (await call(owner, "GET", thread)).json()["items"]
    assert [(row["id"], row["quote"]) for row in own_page] == [(reply_id, None)]
    own_comment = (await call(borrower, "GET", thread)).json()["items"][0]
    assert own_comment["id"] == root_id
    assert (own_comment["status"], own_comment["hide_source"]) == ("hidden", "editor")
    assert own_comment["can_hide"] is False
    assert own_comment["can_edit"] is False
    stale_reply = await call(owner, "POST", thread, reply_data, key=reply_key)
    assert stale_reply.status_code == 409, stale_reply.text
    stale_edit = await call(
        owner, "PUT", f"{thread}/{reply_id}", {"body": reply_data["body"]}, key=edit_key
    )
    assert stale_edit.status_code == 409, stale_edit.text
    cached_root = await call(borrower, "POST", thread, original, key=original_key)
    assert cached_root.status_code == 404, cached_root.text
    assert all(
        original["body"] not in r.text for r in (stale_reply, stale_edit, cached_root)
    )

    await _assert_single_curation_audit(owner, UUID(root_id), original["body"])

    assert (
        await call(owner, "DELETE", f"{PAGES}/{page}/posts/{publication}")
    ).status_code == 204
    replay = await call(owner, "PUT", hide, key=key)
    assert replay.status_code == 404, replay.text


async def test_personal_curation_cannot_cross_threads_or_inherit_club_editing(
    owner: Account, borrower: Account
) -> None:
    page = await personal(owner)
    other = await club(owner)
    first = (await post(owner, page))["id"]
    sibling = (await post(owner, page))["id"]
    club_post = (await post(owner, other))["id"]
    thread = f"{PAGES}/{page}/posts/{first}/comments"
    club_thread = f"{PAGES}/{other}/posts/{club_post}/comments"
    body = {"body": "Synthetic comment for exact scoping"}
    write = await call(borrower, "POST", thread, body)
    club_write = await call(borrower, "POST", club_thread, body)
    assert write.status_code == club_write.status_code == 201
    personal_id = write.json()["id"]
    club_comment = club_write.json()["id"]
    for wrong in (
        f"{PAGES}/{page}/posts/{sibling}/comments/{personal_id}/hide",
        f"{thread}/{club_comment}/hide",
    ):
        result = await call(owner, "PUT", wrong)
        assert result.status_code == 404, result.text
    denied = await call(owner, "PUT", f"{club_thread}/{club_comment}/hide")
    assert denied.status_code == 403, denied.text
    for correct, item in ((thread, personal_id), (club_thread, club_comment)):
        listed = await call(owner, "GET", correct)
        assert listed.status_code == 200, listed.text
        assert [(entry["id"], entry["status"]) for entry in listed.json()["items"]] == [
            (item, "published")
        ]


async def test_alumnus_keeps_page_read_access_but_loses_previous_hide_authority(
    owner: Account, borrower: Account
) -> None:
    page = await personal(owner)
    publication = (await post(owner, page))["id"]
    thread = f"{PAGES}/{page}/posts/{publication}/comments"
    ids = []
    for body in ("Previously curated", "Must remain visible"):
        result = await call(borrower, "POST", thread, {"body": body})
        assert result.status_code == 201, result.text
        ids.append(result.json()["id"])
    hide = f"{thread}/{ids[0]}/hide"
    key = str(uuid4())
    assert (await call(owner, "PUT", hide, key=key)).status_code == 204
    db = owner.auth.db
    await db.execute(
        update(User).where(User.id == user_id(owner)).values(account_type="alumni")
    )
    await db.commit()

    view = await call(owner, "GET", thread)
    assert view.status_code == 200, view.text
    assert [(row["id"], row["can_hide"]) for row in view.json()["items"]] == [
        (ids[1], False)
    ]
    assert (await call(owner, "PUT", hide, key=key)).status_code == 403
    assert (await call(owner, "PUT", f"{thread}/{ids[1]}/hide")).status_code == 403


async def test_owner_never_overwrites_moderation_or_deleted_comment(
    owner: Account, borrower: Account
) -> None:
    page = await personal(owner)
    publication = (await post(owner, page))["id"]
    thread = f"{PAGES}/{page}/posts/{publication}/comments"
    protected = await call(borrower, "POST", thread, {"body": "Protected text"})
    removed = await call(borrower, "POST", thread, {"body": "Deleted text"})
    assert protected.status_code == removed.status_code == 201
    protected_id = UUID(protected.json()["id"])
    removed_id = removed.json()["id"]
    decision = uuid4()
    db = owner.auth.db
    # Isolated fixture only: represent a prior moderator decision without
    # inventing a page-comment moderation endpoint.
    await db.execute(
        update(PublicationComment)
        .where(PublicationComment.id == protected_id)
        .values(
            status="hidden", hide_source="moderator", moderation_decision_id=decision
        )
    )
    await db.commit()
    assert (await call(borrower, "DELETE", f"{thread}/{removed_id}")).status_code == 204
    for comment_id in (str(protected_id), removed_id):
        response = await call(owner, "PUT", f"{thread}/{comment_id}/hide")
        assert response.status_code == 404, response.text
        assert "Protected text" not in response.text
        assert "Deleted text" not in response.text
    row = await db.get_one(PublicationComment, protected_id, populate_existing=True)
    assert (row.status, row.hide_source, row.moderation_decision_id) == (
        "hidden",
        "moderator",
        decision,
    )
    assert (
        await db.scalar(
            select(AuditRecord.id).where(AuditRecord.action == "community.comment.hide")
        )
        is None
    )
