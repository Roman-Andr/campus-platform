#!/usr/bin/env python3
"""Record one public API probe per UTC minute and deliver incident alerts."""

import argparse
import json
import logging
import re
import sqlite3
import subprocess
import tomllib
from contextlib import closing
from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path
from urllib.parse import urlencode, urlsplit

import fcntl

SECONDS_PER_MINUTE = 60
MAX_DOWNTIME_MINUTES = 432
TLS_ERRORS = {35, 51, 53, 54, 58, 59, 60, 66, 77, 82, 83, 90, 91, 98}
SCHEMA = """
CREATE TABLE IF NOT EXISTS samples (
    minute INTEGER PRIMARY KEY,
    result TEXT NOT NULL,
    http_status INTEGER
);
CREATE TABLE IF NOT EXISTS alerts (
    minute INTEGER PRIMARY KEY,
    kind TEXT NOT NULL,
    result TEXT NOT NULL,
    http_status INTEGER,
    next_attempt INTEGER NOT NULL,
    delivered INTEGER NOT NULL DEFAULT 0
);
"""


@dataclass(frozen=True)
class Settings:
    health_url: str
    probe_timeout_seconds: int
    telegram_timeout_seconds: int
    failure_threshold: int
    recovery_threshold: int
    telegram_retry_minutes: int

    @classmethod
    def load(cls, path):
        with path.open("rb") as file:
            settings = cls(**tomllib.load(file))
        url = urlsplit(settings.health_url)
        if (
            not url.hostname
            or url.username is not None
            or url.query
            or url.fragment
            or not (
                url.scheme == "https"
                or (url.scheme == "http" and url.hostname in {"127.0.0.1", "::1"})
            )
        ):
            raise ValueError("Invalid health URL")
        for key, value in vars(settings).items():
            if key != "health_url" and (type(value) is not int or value < 1):
                raise ValueError("Settings must be positive integers")
        if settings.probe_timeout_seconds + settings.telegram_timeout_seconds > 50:
            raise ValueError("Timeouts must leave time to persist results")
        return settings


def transfer(timeout, *arguments, config=None):
    # --disable must be first. Ignore proxies and user curl settings.
    try:
        response = subprocess.run(
            [
                "curl",
                "--disable",
                "--silent",
                "--globoff",
                "--noproxy",
                "*",
                "--proto",
                "=http,https",
                "--max-time",
                str(timeout),
                "--max-filesize",
                "16384",
                "--write-out",
                "%{http_code}",
                *arguments,
            ],
            input=config,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=timeout + 1,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return 28, None, b""
    body, status = response.stdout[:-3], response.stdout[-3:]
    return response.returncode, int(status) or None if status.isdigit() else None, body


def json_field(body, field):
    try:
        document = json.loads(body)
    except (ValueError, RecursionError):
        return None
    return document.get(field) if isinstance(document, dict) else None


def probe(settings):
    code, status, body = transfer(
        settings.probe_timeout_seconds,
        "--header",
        "Cache-Control: no-cache",
        "--url",
        settings.health_url,
    )
    if code == 28:
        return "timeout", status
    if code in TLS_ERRORS:
        return "tls", status
    if code == 63 or (
        code == 0 and (status != 200 or json_field(body, "status") != "ok")
    ):
        return "http", status
    if code:
        return "network", status
    return "ok", status


def telegram(timeout, credentials, message):
    try:
        token = (credentials / "telegram-token").read_text().strip()
        chat = (credentials / "telegram-chat-id").read_text().strip()
        if not re.fullmatch(r"[0-9]+:[A-Za-z0-9_-]+", token) or not re.fullmatch(
            r"-?[0-9]+", chat
        ):
            return False
        payload = urlencode({"chat_id": chat, "text": message})
        # Standard input keeps the token and chat ID out of the process arguments.
        config = f'url = "https://api.telegram.org/bot{token}/sendMessage"\ndata = "{payload}"\n'
        code, status, body = transfer(timeout, "--config", "-", config=config.encode())
    except (OSError, UnicodeError):
        return False
    return code == 0 and status == 200 and json_field(body, "ok") is True


def record_sample(db, settings, minute, result, status):
    healthy = result == "ok"
    threshold = settings.recovery_threshold if healthy else settings.failure_threshold
    with db:
        db.execute("INSERT INTO samples VALUES (?, ?, ?)", (minute, result, status))
        last_alert = db.execute(
            "SELECT kind FROM alerts ORDER BY minute DESC LIMIT 1"
        ).fetchone()
        incident_open = last_alert == ("incident",)
        if incident_open != healthy:
            return
        # A missing minute or a sample of the opposite state breaks the streak.
        (count,) = db.execute(
            "SELECT count(*) FROM samples WHERE minute >= ? AND (result = 'ok') = ?",
            (minute - threshold + 1, healthy),
        ).fetchone()
        if count == threshold:
            kind = "recovery" if healthy else "incident"
            db.execute(
                "INSERT INTO alerts (minute, kind, result, http_status, next_attempt) "
                "VALUES (?, ?, ?, ?, ?)",
                (minute, kind, result, status, minute),
            )


def deliver_alert(db, settings, minute, notify):
    alert = db.execute(
        "SELECT minute, kind, result, http_status, next_attempt "
        "FROM alerts WHERE delivered = 0 ORDER BY minute LIMIT 1"
    ).fetchone()
    if alert is None or alert[4] > minute:
        return
    observed, kind, result, status, _ = alert
    timestamp = datetime.fromtimestamp(observed * SECONDS_PER_MINUTE, UTC).isoformat()
    detail = f"{result} (HTTP {status})" if status is not None else result
    message = f"Campus API {kind} at {timestamp}: {detail}"
    # Persist the retry deadline before sending so a crash cannot cause a retry storm.
    with db:
        db.execute(
            "UPDATE alerts SET next_attempt = ? WHERE minute = ?",
            (minute + settings.telegram_retry_minutes, observed),
        )
    if notify(message):
        with db:
            db.execute("UPDATE alerts SET delivered = 1 WHERE minute = ?", (observed,))
        logging.info("Telegram delivered: %s", kind)
    else:
        logging.warning("Telegram delivery failed: %s remains queued", kind)


def observe(database, settings, minute, notify):
    # systemd serializes timer runs. Use the same lock for manual invocations.
    with database.with_suffix(database.suffix + ".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        with closing(sqlite3.connect(database)) as db:
            db.executescript(SCHEMA)
            (latest,) = db.execute("SELECT max(minute) FROM samples").fetchone()
            if latest is not None and minute <= latest:
                logging.info(
                    "Probe skipped: minute already sampled or clock moved back"
                )
                return 0
            result, status = probe(settings)
            record_sample(db, settings, minute, result, status)
            logging.info(
                "Probe: %s, HTTP %s", result, status if status is not None else "-"
            )
            deliver_alert(db, settings, minute, notify)
    return 0 if result == "ok" else 3


def month_bounds(month):
    start = datetime.strptime(month, "%Y-%m").replace(tzinfo=UTC)
    if start.strftime("%Y-%m") != month:
        raise ValueError("Expected YYYY-MM")
    if start.month == 12:
        end = start.replace(year=start.year + 1, month=1)
    else:
        end = start.replace(month=start.month + 1)
    return int(start.timestamp()) // SECONDS_PER_MINUTE, int(
        end.timestamp()
    ) // SECONDS_PER_MINUTE


def monthly_report(database, month):
    start, end = month_bounds(month)
    if end * SECONDS_PER_MINUTE > datetime.now(UTC).timestamp():
        raise ValueError("Expected a completed UTC month")
    with closing(
        sqlite3.connect(database.resolve().as_uri() + "?mode=ro", uri=True)
    ) as db:
        up, down = db.execute(
            "SELECT coalesce(sum(result = 'ok'), 0), coalesce(sum(result <> 'ok'), 0) "
            "FROM samples WHERE minute >= ? AND minute < ?",
            (start, end),
        ).fetchone()
    total = end - start
    missing = total - up - down
    budget = min(total // 100, MAX_DOWNTIME_MINUTES)
    if down > budget:
        outcome = "not_met"
    elif down + missing <= budget:
        outcome = "met"
    else:
        outcome = "insufficient_data"
    return {
        "month_utc": month,
        "expected_minutes": total,
        "available_minutes": up,
        "unavailable_minutes": down,
        "unobserved_minutes": missing,
        "availability_lower_percent": round(100 * up / total, 6),
        "availability_upper_percent": round(100 * (up + missing) / total, 6),
        "downtime_budget_minutes": budget,
        "objective": outcome,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    check = commands.add_parser(
        "probe", help="Record a probe and try the oldest due alert"
    )
    check.add_argument("--config", type=Path, required=True)
    check.add_argument("--credentials", type=Path, required=True)
    report = commands.add_parser("report", help="Report a completed UTC calendar month")
    report.add_argument("month", metavar="YYYY-MM")
    for command in (check, report):
        command.add_argument("--database", type=Path, required=True)
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")

    if args.command == "report":
        try:
            print(json.dumps(monthly_report(args.database, args.month), indent=2))
        except (OSError, ValueError, sqlite3.Error):
            logging.error(
                "Report requires a completed UTC month (YYYY-MM) and a readable history"
            )
            return 1
        return 0

    try:
        settings = Settings.load(args.config)
    except (OSError, ValueError, TypeError, AttributeError):
        logging.error("Invalid or unreadable observer configuration")
        return 1

    def notify(message):
        return telegram(settings.telegram_timeout_seconds, args.credentials, message)

    try:
        minute = int(datetime.now(UTC).timestamp()) // SECONDS_PER_MINUTE
        return observe(args.database, settings, minute, notify)
    except (OSError, sqlite3.Error):
        logging.error(
            "Unable to run probe or persist observation; check curl and state directory"
        )
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
