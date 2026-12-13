"""Collect private exporters and verify server-side latency thresholds."""

import math
from collections import defaultdict
from itertools import pairwise
from time import time

import psutil
import requests
from plan import READ_THRESHOLD, SEARCH_THRESHOLD, WRITE_THRESHOLD
from prometheus_client.parser import text_string_to_metric_families

API_BUCKET = "campus_http_request_duration_seconds_bucket"
UPTIME = "campus_process_uptime_seconds"
OPERATIONS = {
    ("GET", "/listings", "default"): ("feed", READ_THRESHOLD),
    ("GET", "/listings/{listing_id}", "default"): ("card", READ_THRESHOLD),
    ("GET", "/users/{user_id}", "default"): ("profile", READ_THRESHOLD),
    ("GET", "/listings", "search"): ("search", SEARCH_THRESHOLD),
    ("POST", "/listings/{listing_id}/reservations", "default"): (
        "reserve",
        WRITE_THRESHOLD,
    ),
    ("POST", "/listings/{listing_id}/responses", "default"): (
        "respond",
        WRITE_THRESHOLD,
    ),
    ("POST", "/chats/{chat_id}/messages", "default"): ("message", WRITE_THRESHOLD),
    ("POST", "/listings/{listing_id}/signup", "default"): ("signup", WRITE_THRESHOLD),
}
PROM_QUERIES = {
    "health": 'up{job=~"campus-(api|worker|scheduler)"}',
    "uptime": 'campus_process_uptime_seconds{job=~"campus-(api|worker|scheduler)"}',
    "db_jobs": "campus_jobs",
    "queue_age": "campus_job_oldest_pending_age_seconds",
    "deadline_overdue": "campus_deadline_overdue_seconds",
    "task_executions": "campus_task_executions_total",
    "redis_queue": "campus_task_queue_messages",
    "redis_queue_age": "campus_task_queue_oldest_age_seconds",
}


def snapshot(urls, destination, suffix):
    result = {}
    for index, url in enumerate(urls):
        response = requests.get(url, timeout=4)
        response.raise_for_status()
        (destination / f"api-{index}-{suffix}.prom").write_text(response.text)
        result[index] = parse_snapshot(response.text)
    return result


def parse_snapshot(text):
    samples = [
        sample
        for family in text_string_to_metric_families(text)
        for sample in family.samples
    ]
    uptime = next(sample.value for sample in samples if sample.name == UPTIME)
    buckets = {
        tuple(
            sample.labels[k] for k in ("method", "route", "operation", "status", "le")
        ): sample.value
        for sample in samples
        if sample.name == API_BUCKET
    }
    if (
        not math.isfinite(uptime)
        or uptime < 0
        or any(not math.isfinite(count) or count < 0 for count in buckets.values())
    ):
        raise ValueError("API snapshot contains invalid counters")
    return uptime, buckets


def server_latency(before, after, client_counts):
    changes = defaultdict(lambda: defaultdict(float))
    observed = {}
    errors = []
    for target, (uptime, old) in before.items():
        new_uptime, new = after[target]
        if new_uptime < uptime or old.keys() - new.keys():
            errors.append(f"API exporter {target} restarted during measurement")
        for (method, route, tag, status, bound), count in new.items():
            key = (method, route.removeprefix("/api/v1"), tag)
            if key not in OPERATIONS:
                continue
            operation, _ = OPERATIONS[key]
            delta = count - old.get((method, route, tag, status, bound), 0)
            if delta < 0:
                errors.append(f"API bucket reset during measurement for {operation}")
            if delta > 0 and not status.startswith("2"):
                errors.append(f"API returned HTTP {status} during {operation}")
            changes[operation][float(bound)] += delta

    for operation, threshold in OPERATIONS.values():
        values = changes[operation]
        count = values.get(math.inf, 0)
        rank = math.ceil(0.95 * count)
        upper_bound = min(
            (bound for bound, n in values.items() if n >= rank), default=math.inf
        )
        observed[operation] = {
            "server_samples": count,
            "client_samples": client_counts[operation],
            "p95_bucket_upper_seconds": upper_bound
            if math.isfinite(upper_bound)
            else None,
            "threshold_seconds": threshold,
            "within_threshold": count > 0 and values.get(threshold, 0) >= rank,
        }
        if count == 0 or count != client_counts[operation]:
            errors.append(f"API and generator sample totals disagree for {operation}")
        if threshold not in values:
            errors.append(f"API exporter lacks exact SLO bucket for {operation}")
    return observed, sorted(set(errors))


def prometheus_errors(metrics, started, finished):
    errors = []
    for name in PROM_QUERIES:
        series = metrics.get(name, [])
        if not series or any(not row.get("values") for row in series):
            errors.append(f"Prometheus series {name} is missing or empty")
        if any(
            not math.isfinite(float(value)) or float(value) < 0
            for row in series
            for _, value in row.get("values", [])
        ):
            errors.append(f"Prometheus series {name} contains invalid observations")
        for row in series:
            timestamps = [float(at) for at, _ in row.get("values", [])]
            if (
                len(timestamps) < 2
                or any(not math.isfinite(at) for at in timestamps)
                or timestamps[0] > started + 15
                or timestamps[-1] < finished - 15
                or any(
                    not 0 < right - left <= 15 for left, right in pairwise(timestamps)
                )
            ):
                errors.append(
                    f"Prometheus series {name} does not cover the measurement window"
                )
    health = metrics.get("health", [])
    if {row["metric"]["job"] for row in health} != {
        "campus-api",
        "campus-worker",
        "campus-scheduler",
    } or any(float(value) != 1 for row in health for _, value in row["values"]):
        errors.append("Prometheus has missing or down process targets")
    # Both range queries use the same evaluation grid. A task missing even
    # one point while its worker was up is not a measured zero.
    workers = {
        row["metric"].get("instance"): [at for at, _ in row["values"]]
        for row in health
        if row["metric"]["job"] == "campus-worker"
    }
    tasks = metrics.get("task_executions", [])
    if {
        row.get("metric", {}).get("instance") for row in tasks
    } != workers.keys() or any(
        workers.get(row.get("metric", {}).get("instance"))
        != [at for at, _ in row.get("values", [])]
        for row in tasks
    ):
        errors.append(
            "Prometheus series task_executions does not cover all worker samples"
        )
    if any(
        not math.isfinite(float(value)) or not 0 <= float(value) <= 60
        for row in metrics.get("deadline_overdue", [])
        for _, value in row["values"]
    ):
        errors.append(
            "Prometheus deadlines are overdue by over 60 seconds or unmeasured"
        )
    return errors


def prom_range(base, started, finished):
    data = {}
    for name, query in PROM_QUERIES.items():
        response = requests.get(
            base.rstrip("/") + "/api/v1/query_range",
            params={"query": query, "start": started, "end": finished, "step": 5},
            timeout=10,
        )
        response.raise_for_status()
        payload = response.json()
        if payload["status"] != "success":
            raise RuntimeError(f"Prometheus query failed ({name})")
        data[name] = payload["data"]["result"]
    return data


def generator_snapshot(process, active, lag):
    memory = psutil.virtual_memory()
    return {
        "at": time(),
        "online": active,
        "scheduler_lag_seconds": lag,
        "process_cpu_percent": process.cpu_percent(),
        "process_rss_bytes": process.memory_info().rss,
        "host_cpu_percent": psutil.cpu_percent(),
        "host_memory_available_bytes": memory.available,
        "host_memory_total_bytes": memory.total,
    }
