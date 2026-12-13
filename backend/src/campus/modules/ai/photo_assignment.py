"""Copy a confirmed private chat photo into its owner's listing."""

from collections.abc import Sequence
from typing import TYPE_CHECKING
from uuid import UUID

from botocore.exceptions import BotoCoreError, ClientError
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import aliased

from campus.core import clock
from campus.core.config import Settings, get_settings
from campus.core.i18n import N_
from campus.core.jobs import JobInfo
from campus.core.outbox import add_message, outbox_handlers
from campus.core.storage import Storage, storage_io
from campus.core.web import Problem, ProblemError, ProblemType
from campus.core.web.problems import NOT_FOUND
from campus.modules.ai.attachments import ready_photos
from campus.modules.ai.conversations import lock_assistant_owner
from campus.modules.ai.models import (
    ActionState,
    AssistantAction,
    AssistantConversation,
    AssistantTurn,
)

if TYPE_CHECKING:
    from campus.modules.files import File
    from campus.modules.listings import Listing

ATTACH_PHOTO = "attach_assistant_photo"
PHOTO_DRAFT = "create_giveaway_photo_draft"
HELP_PHOTO_DRAFT = "create_help_photo_draft"
PHOTO_DRAFT_KINDS = {PHOTO_DRAFT: "giveaway", HELP_PHOTO_DRAFT: "help"}
PHOTO_OPERATIONS = frozenset({ATTACH_PHOTO, *PHOTO_DRAFT_KINDS})
ATTACH_JOB = "assistant.attach_photo"
ATTACH_FAILED = ProblemType(
    "assistant-photo-not-attached",
    409,
    N_("The photo could not be attached"),
    N_("Reopen the listing before trying again."),
)
CHOOSE_PHOTO = ProblemType(
    "assistant-photo-selection-required",
    409,
    N_("Choose a photo to attach"),
    N_("Send just the photo you want to attach and name its listing."),
)


async def choose_photo(
    session: AsyncSession,
    settings: Settings,
    owner_id: UUID,
    conversation_id: UUID,
    incoming: Sequence[UUID],
) -> UUID:
    # The model never chooses a raw UUID. Only a single photo in the
    # current or latest retained photo message is unambiguous.
    choices = incoming
    if not choices:
        choices = (
            await session.scalar(
                select(AssistantTurn.photo_ids)
                .where(
                    AssistantTurn.user_id == owner_id,
                    AssistantTurn.conversation_id == conversation_id,
                    AssistantTurn.answer.is_not(None),
                    AssistantTurn.created_at
                    > clock.now() - settings.assistant_history_retention,
                    AssistantTurn.photo_ids != [],
                )
                .order_by(AssistantTurn.created_at.desc(), AssistantTurn.id.desc())
                .limit(1)
            )
            or []
        )
    if len(choices) != 1:
        raise ProblemError(CHOOSE_PHOTO)
    await ready_photos(session, owner_id, choices)
    return choices[0]


async def _retained(
    session: AsyncSession,
    settings: Settings,
    owner_id: UUID,
    turn_id: UUID,
    source: UUID,
) -> bool:
    origin = aliased(AssistantTurn)
    conversation_id = (
        select(origin.conversation_id)
        .join(AssistantConversation, origin.conversation_id == AssistantConversation.id)
        .where(
            origin.id == turn_id,
            origin.user_id == owner_id,
            AssistantConversation.user_id == owner_id,
            AssistantConversation.deleted_at.is_(None),
        )
        .scalar_subquery()
    )
    query = select(AssistantTurn.id).where(
        AssistantTurn.user_id == owner_id,
        AssistantTurn.conversation_id == conversation_id,
        AssistantTurn.answer.is_not(None),
        AssistantTurn.created_at > clock.now() - settings.assistant_history_retention,
        AssistantTurn.photo_ids.contains([source]),
    )
    return bool(await session.scalar(select(query.exists())))


def validate_listing(listing: Listing, owner_id: UUID) -> None:
    from campus.modules.listings import FORBIDDEN, require_live  # noqa: PLC0415

    if listing.author_id != owner_id:
        raise ProblemError(FORBIDDEN)
    if listing.purged_at is not None or listing.is_document_notice:
        raise ProblemError(ATTACH_FAILED)
    try:
        require_live(listing)
    except ProblemError as exc:
        raise ProblemError(ATTACH_FAILED) from exc


def validate_photo_target(
    listing: Listing, owner_id: UUID, row: AssistantAction, version: int | None
) -> None:
    if row.operation == ATTACH_PHOTO:
        validate_listing(listing, owner_id)
    elif row.operation in PHOTO_DRAFT_KINDS:
        from campus.modules.listings import ListingStatus  # noqa: PLC0415

        if (
            listing.author_id != owner_id
            or listing.kind != PHOTO_DRAFT_KINDS[row.operation]
            or listing.status != ListingStatus.DRAFT
            or listing.purged_at is not None
            or listing.is_document_notice
        ):
            raise ProblemError(ATTACH_FAILED)
    else:
        raise ProblemError(ATTACH_FAILED)
    if version is None or listing.version != version:
        raise ProblemError(ATTACH_FAILED)


async def _listing_files(
    session: AsyncSession, listing_id: UUID, settings: Settings, *, empty_only: bool
) -> list[UUID]:
    from campus.modules.files import File  # noqa: PLC0415

    ids = list(
        await session.scalars(
            select(File.id)
            .where(File.listing_id == listing_id)
            .order_by(File.position, File.id)
        )
    )
    if len(ids) >= settings.photo_listing_limit or (empty_only and ids):
        raise ProblemError(ATTACH_FAILED)
    return ids


async def queue_attachment(
    session: AsyncSession,
    settings: Settings,
    owner_id: UUID,
    row: AssistantAction,
    *,
    target: tuple[UUID, int] | None = None,
) -> None:
    from campus.modules.files import File, expire_later  # noqa: PLC0415
    from campus.modules.listings import locked  # noqa: PLC0415

    listing_id, version = target or (row.target_id, row.target_version)
    listing = await locked(session, listing_id)
    validate_photo_target(listing, owner_id, row, version)
    photo_id = UUID(row.parameters["photo_id"])
    if not await _retained(session, settings, owner_id, row.turn_id, photo_id):
        raise ProblemError(NOT_FOUND)
    await _listing_files(
        session, listing.id, settings, empty_only=row.operation in PHOTO_DRAFT_KINDS
    )
    await ready_photos(session, owner_id, [photo_id])
    now = clock.now()
    # Keep a tracked destination even if storage succeeds but the later DB
    # transaction rolls back. A retry reuses this id and its two object keys.
    destination = File(
        id=row.id,
        owner_id=owner_id,
        purpose="listing_photo",
        key=f"photos/{row.id}",
        upload_expires_at=now,
        expires_at=now + settings.photo_unattached_ttl,
        status="pending",
    )
    session.add(destination)
    await session.flush()
    await expire_later(session, destination)
    add_message(
        session,
        ATTACH_JOB,
        {"action_id": str(row.id), "owner_id": str(owner_id)},
    )


async def _owned_attachment(
    session: AsyncSession, owner_id: UUID, action_id: UUID
) -> AssistantAction | None:
    return await session.scalar(
        select(AssistantAction)
        .join(AssistantTurn, AssistantTurn.id == AssistantAction.turn_id)
        .where(
            AssistantAction.id == action_id,
            AssistantTurn.user_id == owner_id,
            AssistantAction.operation.in_(PHOTO_OPERATIONS),
            AssistantAction.state == ActionState.CONFIRMED,
        )
        .with_for_update(of=AssistantAction)
    )


async def _write_variants(storage: Storage, source: File, destination: File) -> None:
    for suffix in ("/photo", "/preview"):
        # No source bytes, metadata, signed URL or provider call is used.
        await storage_io(
            storage.copy_photo_variant, source.key + suffix, destination.key + suffix
        )


async def _apply_attachment(
    session: AsyncSession, settings: Settings, owner_id: UUID, row: AssistantAction
) -> None:
    from campus.modules.files import (  # noqa: PLC0415
        File,
        replace_listing_photos,
    )
    from campus.modules.identity import (  # noqa: PLC0415
        active_block,
        lock_affiliation_user,
    )
    from campus.modules.listings import locked  # noqa: PLC0415
    from campus.modules.university import AccountType  # noqa: PLC0415

    listing = await locked(session, row.target_id)
    validate_photo_target(listing, owner_id, row, row.target_version)
    user = await lock_affiliation_user(session, owner_id)
    if (
        user.deletion_due_at is not None
        or user.anonymized_at is not None
        or not user.profile_complete
        or user.account_type not in (AccountType.STUDENT, AccountType.EMPLOYEE)
        or await active_block(session, owner_id) is not None
    ):
        raise ProblemError(ATTACH_FAILED)
    ordered = await _listing_files(
        session, listing.id, settings, empty_only=row.operation in PHOTO_DRAFT_KINDS
    )
    source_id = UUID(row.parameters["photo_id"])
    if not await _retained(session, settings, owner_id, row.turn_id, source_id):
        raise ProblemError(ATTACH_FAILED)
    # Acquire the complete file set in the same stable order as the gallery
    # writer before copying anything. The gallery helper below only re-locks
    # a subset of these rows, so its destination cannot invert their order.
    files = await session.scalars(
        select(File)
        .where(
            File.id.in_([*ordered, source_id, row.id]) | (File.listing_id == listing.id)
        )
        .order_by(File.id)
        .with_for_update()
    )
    by_id = {file.id: file for file in files}
    if row.operation in PHOTO_DRAFT_KINDS and any(
        file.listing_id == listing.id for file in by_id.values()
    ):
        raise ProblemError(ATTACH_FAILED)
    source = (await ready_photos(session, owner_id, [source_id]))[0]
    destination = by_id.get(row.id)
    if (
        destination is None
        or destination.owner_id != owner_id
        or destination.status != "pending"
        or destination.expires_at <= clock.now()
    ):
        raise ProblemError(ATTACH_FAILED)
    # File locks and checks may have outlasted the listing lifetime.
    if row.operation == ATTACH_PHOTO:
        validate_listing(listing, owner_id)
    await _write_variants(Storage(settings), source, destination)
    destination.status = "ready"
    destination.size = source.size
    await replace_listing_photos(
        session, listing, owner_id, [*ordered, destination.id], settings
    )
    listing.version += 1
    if row.operation == HELP_PHOTO_DRAFT:
        row.target_version = listing.version


def _record_failure(row: AssistantAction) -> None:
    row.transition(ActionState.FAILED)
    row.failure = Problem(
        type=ATTACH_FAILED.uri,
        title=ATTACH_FAILED.title,
        status=ATTACH_FAILED.status,
        code=ATTACH_FAILED.code,
        detail=ATTACH_FAILED.detail,
    ).model_dump(mode="json")


@outbox_handlers.register(ATTACH_JOB)
async def apply_attachment(session: AsyncSession, job: JobInfo) -> None:
    from campus.modules.identity import lock_account_access  # noqa: PLC0415

    settings = get_settings()
    owner_id = UUID(job.payload["owner_id"])
    await lock_account_access(session, owner_id)
    # Match confirmation's order; erasure also takes the owner lock before
    # deleting turns/actions and retiring their source photos.
    await lock_assistant_owner(session, owner_id)
    row = await _owned_attachment(session, owner_id, UUID(job.payload["action_id"]))
    if row is None:
        return
    try:
        async with session.begin_nested():
            await _apply_attachment(session, settings, owner_id, row)
    except ProblemError:
        await session.refresh(row)
        _record_failure(row)
    except ClientError, BotoCoreError, RuntimeError:
        if job.attempt < settings.job_max_attempts:
            raise
        await session.refresh(row)
        _record_failure(row)
    else:
        row.transition(ActionState.EXECUTED)
