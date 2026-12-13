"""Synthetic profiles and access-control fixtures for the load dataset."""

from collections import defaultdict
from dataclasses import dataclass
from datetime import datetime, timedelta
from random import Random
from uuid import UUID, uuid7

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from campus.modules import identity, points, university
from campus.seed.sample_options import ACCOUNT_TYPES, SampleOptions
from campus.seed.sample_rows import Rows

EMAIL_DOMAIN = "campus-load.invalid"
BASE_STUDENTS = 12
ACCOUNT_BATCH_SIZE = 500


@dataclass(frozen=True, slots=True)
class Account:
    id: UUID
    city: UUID
    faculty: UUID
    dormitory: UUID | None
    kind: str


async def create_accounts(  # noqa: PLR0913 - seed parameters
    session: AsyncSession,
    options: SampleOptions,
    rng: Random,
    now: datetime,
    *,
    joined_at: datetime,
    points_start_units: int,
) -> list[Account]:
    reference = university.read_seed_file(university.DEFAULT_SEED_FILE)
    await university.seed_reference_data(session, reference)
    cities = list(
        await session.scalars(
            select(university.City)
            .where(university.City.code.in_([city.code for city in reference.cities]))
            .order_by(university.City.code)
        )
    )
    faculties: dict[UUID, list[UUID]] = defaultdict(list)
    dormitories: dict[UUID, list[UUID]] = defaultdict(list)
    for faculty in await session.scalars(
        select(university.Faculty).order_by(university.Faculty.code)
    ):
        faculties[faculty.city_id].append(faculty.id)
    for dormitory in await session.scalars(
        select(university.Dormitory).order_by(university.Dormitory.code)
    ):
        dormitories[dormitory.city_id].append(dormitory.id)

    kinds = ["student"] * BASE_STUDENTS + list(ACCOUNT_TYPES[1:])
    kinds.extend(
        rng.choices(
            ACCOUNT_TYPES,
            weights=options.account_weights,
            k=options.accounts - len(kinds),
        )
    )
    accounts: list[Account] = []
    rows = Rows()
    for index, kind in enumerate(kinds):
        city = cities[index % len(cities)].id
        # The first students always include same-area peers in every city.
        faculty_id = (
            faculties[city][0] if index < BASE_STUDENTS else rng.choice(faculties[city])
        )
        student = kind == "student"
        dormitory_id = rng.choice(dormitories[city]) if student else None
        if student and index < BASE_STUDENTS:
            dormitory_id = dormitories[city][0]
        account = Account(uuid7(), city, faculty_id, dormitory_id, kind)
        accounts.append(account)
        add_account(rows, index, account, now, joined_at)
        rows.add(
            points.PointAccount,
            user_id=account.id,
            balance_units=points_start_units,
            reserved_units=0,
            version=1,
        )
        rows.add(
            points.PointOperation,
            user_id=account.id,
            kind=points.OperationKind.START,
            balance_delta=points_start_units,
            reserved_delta=0,
            created_at=joined_at,
        )
        if len(accounts) % ACCOUNT_BATCH_SIZE == 0:
            await rows.flush(session)
    rows.add(identity.Block, blocker_id=accounts[0].id, blocked_id=accounts[1].id)
    await rows.flush(session)
    return accounts


def add_account(
    rows: Rows, index: int, account: Account, now: datetime, joined_at: datetime
) -> None:
    private = index % 4 == 0
    email = f"person-{index + 1:05d}@{EMAIL_DOMAIN}"
    student = account.kind == "student"
    rows.add(
        identity.User,
        id=account.id,
        email=email,
        created_at=joined_at,
        # Backdate registration for archive history, but give active fixtures
        # current proof before the scheduler can see the committed snapshot.
        status_confirmed_at=now if account.kind in ("student", "employee") else None,
        first_name="Synthetic",
        last_name=f"Person {index + 1:05d}",
        account_type=account.kind,
        city_id=account.city,
        faculty_id=account.faculty,
        dormitory_id=account.dormitory,
        course=1 + index % 4 if account.kind in ("student", "alumni") else None,
        area_privacy="related" if private else "students",
        message_policy="related" if private else "all",
    )
    rows.add(
        identity.UserEmail,
        user_id=account.id,
        email=email,
        kind="corporate",
        verified_at=joined_at,
        created_at=joined_at,
    )
    if student:
        rows.add(
            identity.Affiliation,
            user_id=account.id,
            kind=identity.AreaKind.FACULTY,
            faculty_id=account.faculty,
            state=identity.AffiliationState.CONFIRMED,
            channel=identity.ConfirmationChannel.LIST,
            confirmed_at=now,
        )
        # Some profiles have a claimed dorm but no permission to read it.
        claimed = index == BASE_STUDENTS - 1 or (index >= BASE_STUDENTS and private)
        rows.add(
            identity.Affiliation,
            user_id=account.id,
            kind=identity.AreaKind.DORMITORY,
            dormitory_id=account.dormitory,
            state=identity.AffiliationState.CLAIMED
            if claimed
            else identity.AffiliationState.CONFIRMED,
            channel=None if claimed else identity.ConfirmationChannel.LIST,
            confirmed_at=None if claimed else now,
            expires_at=None if claimed else now + timedelta(days=365),
        )
    if index < len(identity.Role):
        role = tuple(identity.Role)[index]
        rows.add(
            identity.RoleAssignment,
            user_id=account.id,
            role=role,
            faculty_id=account.faculty if role == identity.Role.HEADMAN else None,
        )
