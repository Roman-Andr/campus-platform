"""Localized CSV representations of the dashboard's aggregate tables."""

import csv
from collections.abc import Callable, Sequence
from enum import StrEnum
from io import StringIO
from typing import TYPE_CHECKING

from fastapi import Response
from pydantic import BaseModel

from campus.core.config import Locale
from campus.core.i18n import N_, translate

if TYPE_CHECKING:
    from campus.modules.administration.dashboard import DashboardStatistics


class DashboardReport(StrEnum):
    ACTIVITY = "activity"
    SCENARIOS = "scenarios"
    CATEGORIES = "categories"
    TRUST = "trust"
    MODERATION_DAILY = "moderation-daily"
    MODERATION_SUMMARY = "moderation-summary"
    AI = "ai"


type Column = tuple[str, str]
type Rows = Callable[[DashboardStatistics], Sequence[BaseModel]]
type ReportTable = tuple[Rows, tuple[Column, ...]]


def _table(rows: Rows, *columns: Column) -> ReportTable:
    return rows, columns


_DAY = ("day", N_("Date"))
_PUBLISHED = ("published", N_("Published"))
_CASE_KIND = ("kind", N_("Case type"))
_REVIEW_METRICS = (
    ("resolved", N_("Resolved")),
    ("median_hours", N_("Median (h)")),
    ("p90_hours", N_("P90 (h)")),
    ("resolved_late", N_("Resolved late")),
)

_REPORTS: dict[DashboardReport, ReportTable] = {
    DashboardReport.ACTIVITY: _table(
        lambda data: data.activity,
        _DAY,
        ("dau", N_("DAU")),
        ("wau", N_("WAU")),
        ("mau", N_("MAU")),
        ("registrations", N_("New registrations")),
    ),
    DashboardReport.SCENARIOS: _table(
        lambda data: data.scenarios,
        _DAY,
        ("kind", N_("Scenario")),
        _PUBLISHED,
        ("completed", N_("Completed")),
    ),
    DashboardReport.CATEGORIES: _table(
        lambda data: data.categories,
        ("name", N_("Category")),
        _PUBLISHED,
    ),
    DashboardReport.TRUST: _table(
        lambda data: data.trust,
        _DAY,
        ("completed_with_meeting", N_("Completions with a meeting")),
        ("qr", N_("QR completions")),
        ("offline_qr", N_("Offline QR completions")),
        ("no_shows", N_("No-shows")),
        ("cancelled_after_acceptance", N_("Cancellations after acceptance")),
        ("late_cancellations", N_("Late cancellations")),
        ("own_case_decisions", N_("Decisions on own cases")),
        ("qr_share", N_("QR share of completions with a meeting")),
    ),
    DashboardReport.MODERATION_DAILY: _table(
        lambda data: data.review_days, _DAY, _CASE_KIND, *_REVIEW_METRICS
    ),
    DashboardReport.MODERATION_SUMMARY: _table(
        lambda data: data.reviews,
        _CASE_KIND,
        ("target_hours", N_("Target (h)")),
        *_REVIEW_METRICS,
        ("open_overdue", N_("Open and overdue at period end")),
    ),
    DashboardReport.AI: _table(
        lambda data: data.ai,
        _DAY,
        ("requests", N_("AI requests")),
        ("input_tokens", N_("Input tokens")),
        ("output_tokens", N_("Output tokens")),
        ("unallocated_tokens", N_("Tokens without a breakdown")),
        ("estimated_cost_usd", N_("Estimated cost (USD)")),
        ("proposed", N_("Proposed actions")),
        ("confirmed", N_("Confirmed actions")),
        ("rejected", N_("Rejected actions")),
        ("expired", N_("Expired actions")),
        ("confirmed_share", N_("Confirmed action share")),
        ("rejected_share", N_("Rejected action share")),
        ("expired_share", N_("Expired action share")),
    ),
}


def csv_cell(value: object) -> object:
    """Keep text cells from being evaluated as spreadsheet formulas."""
    if isinstance(value, str) and (
        value.startswith(("\t", "\r", "\n"))
        or value.lstrip().startswith(("=", "+", "-", "@"))
    ):
        return "'" + value
    return value


def render_dashboard_csv(
    data: DashboardStatistics, report: DashboardReport, locale: Locale
) -> Response:
    rows, columns = _REPORTS[report]
    output = StringIO(newline="")
    writer = csv.writer(output)
    writer.writerow(translate(label, locale) for _, label in columns)
    for row in rows(data):
        values = row.model_dump(mode="json")
        writer.writerow(
            csv_cell(values[f"name_{locale}" if key == "name" else key])
            for key, _ in columns
        )
    filename = f"campus-{report}-{data.start.isoformat()}-{data.end.isoformat()}.csv"
    return Response(
        output.getvalue().encode("utf-8-sig"),
        media_type="text/csv",
        headers={
            "Content-Disposition": f'attachment; filename="{filename}"',
            "Content-Language": locale,
            "Cache-Control": "private, no-store",
        },
    )
