"""Administrator statistics over existing domain records."""

from dataclasses import dataclass
from datetime import UTC, date, datetime, time, timedelta
from typing import Annotated, Literal
from uuid import UUID
from zoneinfo import ZoneInfo

from fastapi import Depends, Query, Request, Response
from pydantic import BaseModel, computed_field
from sqlalchemy import (
    Date,
    DateTime,
    SQLColumnExpression,
    and_,
    case,
    cast,
    column,
    distinct,
    func,
    literal,
    or_,
    select,
    tuple_,
    values,
)
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.sql.elements import ColumnElement

from campus.core import clock
from campus.core.audit import AuditRecord, record_action
from campus.core.config import DASHBOARD_MAU_DAYS, Settings
from campus.core.i18n import N_
from campus.core.web import (
    DbSession,
    Problem,
    ProblemError,
    ProblemType,
    api_router,
    request_locale,
)
from campus.modules.administration.dashboard_csv import (
    DashboardReport,
    render_dashboard_csv,
)
from campus.modules.ai import ActionState, AssistantAction, RequestCharge
from campus.modules.identity import (
    Permissions,
    Role,
    SignInActivity,
    User,
    require_roles,
)
from campus.modules.listings import (
    FOOD_CATEGORY_ID,
    Category,
    CompletionMethod,
    Interaction,
    InteractionStatus,
    Listing,
    ListingEvent,
    Meeting,
)
from campus.modules.moderation import Appeal, ComplaintCase, Dispute
from campus.modules.university import City, Dormitory, Faculty

INVALID_PERIOD = ProblemType(
    "dashboard_period_invalid",
    422,
    N_("The dashboard dates are outside the allowed period."),
)
INVALID_AREA = ProblemType(
    "dashboard_area_invalid", 422, N_("Select one existing dormitory or faculty.")
)

router = api_router(
    prefix="/dashboard",
    tags=["dashboard"],
    dependencies=[Depends(require_roles(Role.ADMINISTRATOR))],
)


class DashboardFilters(BaseModel):
    start: date | None = None
    end: date | None = None
    dormitory_id: UUID | None = None
    faculty_id: UUID | None = None


class ActivityDay(BaseModel):
    day: date
    dau: int = 0
    wau: int = 0
    mau: int = 0
    registrations: int = 0


class ScenarioTotals(BaseModel):
    kind: str
    published: int = 0
    completed: int = 0


class ScenarioDay(ScenarioTotals):
    day: date


class CategoryTotals(BaseModel):
    id: UUID
    name_ru: str
    name_en: str
    published: int


class TrustDay(BaseModel):
    day: date
    completed_with_meeting: int = 0
    qr: int = 0
    offline_qr: int = 0
    no_shows: int = 0
    cancelled_after_acceptance: int = 0
    late_cancellations: int = 0
    own_case_decisions: int = 0

    @computed_field
    def qr_share(self) -> float | None:
        return (
            self.qr / self.completed_with_meeting
            if self.completed_with_meeting
            else None
        )


ReviewKind = Literal["auto_hidden", "complaint", "dispute", "appeal"]


class DashboardReviewSummary(BaseModel):
    kind: ReviewKind
    target_hours: float
    resolved: int = 0
    median_hours: float | None = None
    p90_hours: float | None = None
    resolved_late: int = 0
    open_overdue: int = 0


class ReviewDay(BaseModel):
    day: date
    kind: ReviewKind
    resolved: int
    median_hours: float
    p90_hours: float
    resolved_late: int


class AiDay(BaseModel):
    day: date
    requests: int = 0
    input_tokens: int = 0
    output_tokens: int = 0
    unallocated_tokens: int = 0
    estimated_cost_usd: float | None = 0.0
    proposed: int = 0
    confirmed: int = 0
    rejected: int = 0
    expired: int = 0

    def share(self, outcome: int) -> float | None:
        return outcome / self.proposed if self.proposed else None

    @computed_field
    def confirmed_share(self) -> float | None:
        return self.share(self.confirmed)

    @computed_field
    def rejected_share(self) -> float | None:
        return self.share(self.rejected)

    @computed_field
    def expired_share(self) -> float | None:
        return self.share(self.expired)


class DashboardStatistics(BaseModel):
    start: date
    end: date
    today: date
    max_days: int
    university_timezone: str
    area_timezone: str
    activity: list[ActivityDay]
    scenarios: list[ScenarioDay]
    categories: list[CategoryTotals]
    trust: list[TrustDay]
    reviews: list[DashboardReviewSummary]
    review_days: list[ReviewDay]
    ai: list[AiDay]


DAY = timedelta(days=1)
WEEK_LOOKBACK = timedelta(days=6)
MONTH_LOOKBACK = timedelta(days=DASHBOARD_MAU_DAYS - 1)


@dataclass(frozen=True)
class Period:
    start: date
    end: date
    zone: ZoneInfo

    def days(self) -> list[date]:
        return [
            self.start + DAY * offset
            for offset in range((self.end - self.start).days + 1)
        ]

    def midnight(self, day: date) -> datetime:
        return datetime.combine(day, time.min, self.zone).astimezone(UTC)

    def day(
        self, timestamp: SQLColumnExpression[datetime | None]
    ) -> ColumnElement[date]:
        return cast(func.timezone(self.zone.key, timestamp), Date)

    def includes(
        self, timestamp: SQLColumnExpression[datetime | None]
    ) -> ColumnElement[bool]:
        return and_(
            timestamp >= self.midnight(self.start),
            timestamp < self.midnight(self.end + DAY),
        )


async def area_timezone(
    session: AsyncSession, filters: DashboardFilters, default: str
) -> ZoneInfo:
    if filters.dormitory_id and filters.faculty_id:
        raise ProblemError(INVALID_AREA)
    if not (filters.dormitory_id or filters.faculty_id):
        return ZoneInfo(default)
    area = Dormitory if filters.dormitory_id else Faculty
    timezone = await session.scalar(
        select(City.timezone)
        .join(area, area.city_id == City.id)
        .where(area.id == (filters.dormitory_id or filters.faculty_id))
    )
    if timezone is None:
        raise ProblemError(INVALID_AREA)
    return ZoneInfo(timezone)


def in_area(
    table: type[User] | type[Listing], filters: DashboardFilters
) -> ColumnElement[bool]:
    if filters.dormitory_id:
        return table.dormitory_id == filters.dormitory_id
    if filters.faculty_id:
        return table.faculty_id == filters.faculty_id
    return literal(True)


async def activity(
    session: AsyncSession, period: Period, filters: DashboardFilters
) -> list[ActivityDay]:
    days = (
        values(column("day", Date)).data([(day,) for day in period.days()]).cte("days")
    )
    zone_start = period.midnight(period.start - MONTH_LOOKBACK)
    zone_end = period.midnight(period.end + DAY)
    members = (
        select(
            period.day(SignInActivity.occurred_at).label("day"),
            SignInActivity.user_id,
        )
        .join(User, User.id == SignInActivity.user_id)
        .where(
            SignInActivity.occurred_at >= zone_start,
            SignInActivity.occurred_at < zone_end,
            in_area(User, filters),
        )
        .distinct()
        .subquery()
    )
    registrations = (
        select(period.day(User.created_at).label("day"), func.count().label("count"))
        .where(period.includes(User.created_at), in_area(User, filters))
        .group_by("day")
        .subquery()
    )
    users = distinct(members.c.user_id)
    result = await session.execute(
        select(
            days.c.day,
            func.count(users).filter(members.c.day == days.c.day).label("dau"),
            func.count(users)
            .filter(members.c.day >= days.c.day - WEEK_LOOKBACK.days)
            .label("wau"),
            func.count(users).label("mau"),
            func.coalesce(registrations.c.count, 0).label("registrations"),
        )
        .outerjoin(
            members, members.c.day.between(days.c.day - MONTH_LOOKBACK.days, days.c.day)
        )
        .outerjoin(registrations, registrations.c.day == days.c.day)
        .group_by(days.c.day, registrations.c.count)
        .order_by(days.c.day)
    )
    return [ActivityDay.model_validate(row) for row in result.mappings()]


async def listing_statistics(
    session: AsyncSession, period: Period, filters: DashboardFilters
) -> tuple[list[ScenarioDay], list[CategoryTotals]]:
    published = (
        select(
            period.day(ListingEvent.created_at).label("day"), ListingEvent.listing_id
        )
        .where(
            ListingEvent.action == "published", period.includes(ListingEvent.created_at)
        )
        .distinct()
        .cte("published")
    )
    events = (
        select(
            published.c.day, published.c.listing_id, literal(True).label("published")
        )
        .union_all(
            select(
                period.day(Interaction.completed_at),
                Interaction.listing_id,
                literal(False),
            ).where(
                period.includes(Interaction.completed_at),
                Interaction.status == InteractionStatus.COMPLETED,
            )
        )
        .subquery()
    )
    kind = case((Listing.category_id == FOOD_CATEGORY_ID, "food"), else_=Listing.kind)
    scenarios = await session.execute(
        select(
            events.c.day,
            kind.label("kind"),
            func.count().filter(events.c.published).label("published"),
            func.count().filter(~events.c.published).label("completed"),
        )
        .join(Listing, Listing.id == events.c.listing_id)
        .where(in_area(Listing, filters))
        .group_by(events.c.day, kind)
        .order_by(events.c.day, kind)
    )
    count = func.count(distinct(published.c.listing_id))
    categories = await session.execute(
        select(
            Category.id, Category.name_ru, Category.name_en, count.label("published")
        )
        .select_from(published)
        .join(Listing, Listing.id == published.c.listing_id)
        .join(Category, Category.id == Listing.category_id)
        .where(in_area(Listing, filters))
        .group_by(Category.id)
        .order_by(count.desc(), Category.id)
    )
    return (
        [ScenarioDay.model_validate(row) for row in scenarios.mappings()],
        [CategoryTotals.model_validate(row) for row in categories.mappings()],
    )


async def trust_statistics(
    session: AsyncSession,
    period: Period,
    global_period: Period,
    filters: DashboardFilters,
) -> list[TrustDay]:
    qr = Interaction.completion_method == CompletionMethod.QR
    offline = (
        select(1)
        .where(
            ListingEvent.interaction_id == Interaction.id,
            ListingEvent.status == InteractionStatus.COMPLETED,
            ListingEvent.offline_qr,
        )
        .exists()
    )
    completions = await session.execute(
        select(
            period.day(Interaction.completed_at).label("day"),
            func.count().label("completed_with_meeting"),
            func.count().filter(qr).label("qr"),
            func.count().filter(qr, offline).label("offline_qr"),
        )
        .join(Listing, Listing.id == Interaction.listing_id)
        .outerjoin(Meeting, Meeting.interaction_id == Interaction.id)
        .where(
            period.includes(Interaction.completed_at),
            Interaction.status == InteractionStatus.COMPLETED,
            or_(
                qr,
                and_(
                    Interaction.completion_method == CompletionMethod.MODERATOR,
                    or_(
                        Meeting.scheduled_at.is_not(None),
                        Listing.event_starts_at.is_not(None),
                        Listing.purchase_pickup_at.is_not(None),
                    ),
                ),
            ),
            in_area(Listing, filters),
        )
        .group_by("day")
    )
    no_show = ListingEvent.status == InteractionStatus.NO_SHOW
    cancelled = and_(
        ListingEvent.status == InteractionStatus.CANCELLED,
        or_(
            ListingEvent.previous_status == InteractionStatus.ACCEPTED,
            ListingEvent.details["after_acceptance"].as_boolean().is_(True),
        ),
    )
    incidents = await session.execute(
        select(
            period.day(ListingEvent.created_at).label("day"),
            func.count().filter(no_show).label("no_shows"),
            func.count().filter(cancelled).label("cancelled_after_acceptance"),
            func.count()
            .filter(cancelled, ListingEvent.details["late"].as_boolean().is_(True))
            .label("late_cancellations"),
        )
        .join(Listing, Listing.id == ListingEvent.listing_id)
        .where(
            period.includes(ListingEvent.created_at),
            ListingEvent.interaction_id.is_not(None),
            or_(
                cancelled,
                and_(
                    no_show,
                    ListingEvent.previous_status.is_distinct_from(
                        InteractionStatus.NO_SHOW
                    ),
                ),
            ),
            in_area(Listing, filters),
        )
        .group_by("day")
    )
    own_cases = await session.execute(
        select(
            global_period.day(AuditRecord.occurred_at).label("day"),
            func.count().label("own_case_decisions"),
        )
        .where(
            global_period.includes(AuditRecord.occurred_at),
            AuditRecord.own_case,
            AuditRecord.action.in_(
                (
                    "moderation.complaint.decide",
                    "moderation.dispute.resolve",
                    "moderation.appeal.decide",
                    "moderation.sanction.hide",
                    "moderation.account.block",
                )
            ),
        )
        .group_by("day")
    )
    by_day = {day: TrustDay(day=day) for day in period.days()}
    for result in (completions, incidents, own_cases):
        for row in result.mappings():
            by_day[row.day] = by_day[row.day].model_copy(update=dict(row))
    return list(by_day.values())


async def moderation_statistics(
    session: AsyncSession, period: Period, settings: Settings, now: datetime
) -> tuple[list[DashboardReviewSummary], list[ReviewDay]]:
    targets: dict[ReviewKind, timedelta] = {
        "auto_hidden": settings.auto_hide_target_time,
        "complaint": settings.complaint_target_time,
        "dispute": settings.dispute_target_time,
        "appeal": settings.appeal_target_time,
    }
    auto_hidden = ComplaintCase.auto_hidden_at.is_not(None)
    cases = (
        select(
            case((auto_hidden, "auto_hidden"), else_="complaint").label("kind"),
            func.coalesce(ComplaintCase.auto_hidden_at, ComplaintCase.opened_at).label(
                "opened"
            ),
            ComplaintCase.decided_at.label("decided"),
            case(
                (auto_hidden, literal(targets["auto_hidden"])),
                else_=literal(targets["complaint"]),
            ).label("target"),
        )
        .union_all(
            select(
                literal("dispute"),
                Dispute.opened_at,
                Dispute.resolved_at,
                literal(targets["dispute"]),
            ),
            select(
                literal("appeal"),
                Appeal.created_at,
                Appeal.decided_at,
                literal(targets["appeal"]),
            ),
        )
        .subquery()
    )
    day = period.day(cases.c.decided)
    duration = cases.c.decided - cases.c.opened
    hours = func.extract("epoch", duration) / timedelta(hours=1).total_seconds()
    period_end = period.midnight(period.end + DAY)
    as_of = min(period_end, now)
    resolved = period.includes(cases.c.decided)
    overdue = and_(
        or_(
            cases.c.decided.is_(None),
            cases.c.decided > now
            if now < period_end
            else cases.c.decided >= period_end,
        ),
        cases.c.opened < literal(as_of, DateTime(timezone=True)) - cases.c.target,
    )
    rows = await session.execute(
        select(
            cases.c.kind,
            day.label("day"),
            (
                func.extract("epoch", cases.c.target)
                / timedelta(hours=1).total_seconds()
            ).label("target_hours"),
            func.count().filter(resolved).label("resolved"),
            func.percentile_cont(0.5)
            .within_group(hours)
            .filter(resolved)
            .label("median_hours"),
            func.percentile_cont(0.9)
            .within_group(hours)
            .filter(resolved)
            .label("p90_hours"),
            func.count()
            .filter(resolved, duration > cases.c.target)
            .label("resolved_late"),
            func.count().filter(overdue).label("open_overdue"),
            func.grouping(day).label("summary"),
        )
        .where(or_(resolved, overdue))
        .group_by(
            cases.c.kind,
            cases.c.target,
            func.grouping_sets(tuple_(day), tuple_()),
        )
        .order_by(cases.c.kind, day)
    )
    summaries = {
        kind: DashboardReviewSummary(
            kind=kind, target_hours=target / timedelta(hours=1)
        )
        for kind, target in targets.items()
    }
    daily = []
    for row in rows.mappings():
        if row.summary:
            summary = DashboardReviewSummary.model_validate(row)
            summaries[summary.kind] = summary
        elif row.resolved:
            daily.append(ReviewDay.model_validate(row))
    return list(summaries.values()), daily


async def ai_statistics(
    session: AsyncSession, period: Period, settings: Settings
) -> list[AiDay]:
    charge_day = period.day(RequestCharge.requested_at)
    usage = await session.execute(
        select(
            charge_day.label("day"),
            func.count().label("requests"),
            func.sum(RequestCharge.input_tokens).label("input_tokens"),
            func.sum(RequestCharge.output_tokens).label("output_tokens"),
            func.sum(RequestCharge.unallocated_tokens).label("unallocated_tokens"),
            func.coalesce(
                func.sum(RequestCharge.input_tokens).filter(~RequestCharge.embedding), 0
            ).label("chat_input"),
            func.coalesce(
                func.sum(RequestCharge.input_tokens).filter(
                    RequestCharge.embedding, ~RequestCharge.local
                ),
                0,
            ).label("embedding_input"),
            func.sum(RequestCharge.unallocated_tokens)
            .filter(~RequestCharge.local)
            .label("billable_unallocated"),
        )
        .where(period.includes(RequestCharge.requested_at))
        .group_by(charge_day)
    )
    action_day = period.day(AssistantAction.created_at)
    state = AssistantAction.state
    actions = await session.execute(
        select(
            action_day.label("day"),
            func.count().label("proposed"),
            func.count()
            .filter(
                state.in_(
                    (ActionState.CONFIRMED, ActionState.EXECUTED, ActionState.FAILED)
                )
            )
            .label("confirmed"),
            func.count().filter(state == ActionState.REJECTED).label("rejected"),
            func.count().filter(state == ActionState.EXPIRED).label("expired"),
        )
        .where(period.includes(AssistantAction.created_at))
        .group_by(action_day)
    )

    by_day = {day: AiDay(day=day) for day in period.days()}
    for row in usage.mappings():
        rates = (
            (row.chat_input, settings.dashboard_ai_chat_input_usd_per_million),
            (row.output_tokens, settings.dashboard_ai_chat_output_usd_per_million),
            (row.embedding_input, settings.dashboard_ai_embedding_usd_per_million),
        )
        unknown = row.billable_unallocated or any(
            tokens and rate is None for tokens, rate in rates
        )
        cost = (
            None
            if unknown
            else sum(tokens * (rate or 0) for tokens, rate in rates) / 1_000_000
        )
        by_day[row.day] = AiDay.model_validate(dict(row, estimated_cost_usd=cost))
    for row in actions.mappings():
        by_day[row.day] = by_day[row.day].model_copy(update=dict(row))
    return list(by_day.values())


@router.get(
    "",
    operation_id="getAdminDashboard",
    responses={422: {"model": Problem, "description": "Invalid date range or area."}},
)
async def get_dashboard(
    request: Request,
    session: DbSession,
    filters: Annotated[DashboardFilters, Query()],
) -> DashboardStatistics:
    """Administrator aggregates for inclusive local calendar dates.

    Activity uses rolling 1, 7 and 30 calendar days. Area selection applies
    to current user affiliations and to the explicit area of listings.
    Moderation, own-case decisions and AI are university-wide, grouped in
    the university reporting timezone. Other dates use the selected area's
    city timezone where available.
    """
    return await dashboard_statistics(session, filters, request.app.state.settings)


@router.get(
    "/export/{report}",
    operation_id="exportAdminDashboard",
    response_class=Response,
    responses={
        200: {
            "content": {"text/csv": {"schema": {"type": "string", "format": "binary"}}},
            "headers": {
                "Content-Disposition": {"schema": {"type": "string"}},
                "Content-Language": {"schema": {"type": "string"}},
            },
        },
        422: {"model": Problem, "description": "Invalid report, date range or area."},
    },
)
async def export_dashboard(
    report: DashboardReport,
    request: Request,
    session: DbSession,
    filters: Annotated[DashboardFilters, Query()],
    permissions: Permissions,
) -> Response:
    """Download one dashboard aggregate table with headings in Accept-Language."""
    data = await dashboard_statistics(
        session, filters, request.app.state.settings, report=report
    )
    response = render_dashboard_csv(data, report, request_locale(request))
    await record_action(
        session,
        actor_id=permissions.user_id,
        action="dashboard.report.export",
        object_type="dashboard_report",
        details={
            "report": report,
            "start": data.start,
            "end": data.end,
            "dormitory_id": filters.dormitory_id,
            "faculty_id": filters.faculty_id,
        },
    )
    return response


async def dashboard_statistics(
    session: AsyncSession,
    filters: DashboardFilters,
    settings: Settings,
    *,
    report: DashboardReport | None = None,
) -> DashboardStatistics:
    university_zone = ZoneInfo(settings.dashboard_timezone)
    zone = await area_timezone(session, filters, settings.dashboard_timezone)
    now = clock.now()
    today = now.astimezone(zone).date()
    end = filters.end if filters.end is not None else today
    default_days = min(settings.dashboard_default_days, settings.dashboard_max_days)
    if (
        end > today
        or (filters.start is None and end.toordinal() < default_days)
        or end == date.max
    ):
        raise ProblemError(INVALID_PERIOD)
    start = (
        filters.start if filters.start is not None else end - DAY * (default_days - 1)
    )
    if (
        not start <= end
        or (end - start).days >= settings.dashboard_max_days
        or start.toordinal() <= DASHBOARD_MAU_DAYS
    ):
        raise ProblemError(INVALID_PERIOD)
    period = Period(start, end, zone)
    global_period = Period(start, end, university_zone)

    # A CSV needs one report family, not the whole dashboard.
    def wants(*reports: DashboardReport) -> bool:
        return report is None or report in reports

    scenarios, categories = (
        await listing_statistics(session, period, filters)
        if wants(DashboardReport.SCENARIOS, DashboardReport.CATEGORIES)
        else ([], [])
    )
    reviews, review_days = (
        await moderation_statistics(session, global_period, settings, now)
        if wants(DashboardReport.MODERATION_DAILY, DashboardReport.MODERATION_SUMMARY)
        else ([], [])
    )
    return DashboardStatistics(
        start=start,
        end=end,
        today=today,
        max_days=settings.dashboard_max_days,
        university_timezone=university_zone.key,
        area_timezone=zone.key,
        activity=await activity(session, period, filters)
        if wants(DashboardReport.ACTIVITY)
        else [],
        scenarios=scenarios,
        categories=categories,
        trust=await trust_statistics(session, period, global_period, filters)
        if wants(DashboardReport.TRUST)
        else [],
        reviews=reviews,
        review_days=review_days,
        ai=await ai_statistics(session, global_period, settings)
        if wants(DashboardReport.AI)
        else [],
    )
