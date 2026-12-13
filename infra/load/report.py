"""Validate raw evidence and fail closed on missing measurements or SLO violations."""

import argparse
import hashlib
import json
import math
from collections import Counter
from datetime import datetime
from itertools import pairwise
from pathlib import Path

from monitor import OPERATIONS, parse_snapshot, prometheus_errors, server_latency
from plan import (
    BURST_THRESHOLD,
    DEADLINE_THRESHOLD,
    DELIVERY_THRESHOLD,
    MAX_SCHEDULER_LAG,
    Load,
    save,
)

TRIAL_TARGETS = {
    "accounts": 5000,
    "reads_per_second": 90,
    "writes_per_second": 9,
    "connections": 1500,
    "burst_users": 500,
}


def evaluate(directory, *, smoke=False):
    errors = []
    artifacts = {}

    def content(filename):
        path = directory / filename
        if not path.is_file() or not path.stat().st_size:
            errors.append(f"{filename} is missing or empty (not measured)")
            return b""
        data = path.read_bytes()
        artifacts[filename] = hashlib.sha256(data).hexdigest()
        return data

    def read(filename, *, lines=False):
        data = content(filename)
        if not data:
            return [] if lines else {}
        return (
            [json.loads(line) for line in data.splitlines()]
            if lines
            else json.loads(data)
        )

    generator, database, seed, manifest, invocation = (
        read(name)
        for name in (
            "generator.json",
            "database.json",
            "seed.json",
            "manifest.json",
            "invocation.json",
        )
    )
    report = {
        "mode": "smoke" if smoke else "acceptance",
        "not_measured": [
            "full acceptance profile: 5000 accounts, 90 reads/s, 9 writes/s, 1500 sockets, 500 contenders",
            "acceptance SLOs and resource usage with stand and generator on separate hosts",
        ]
        if smoke
        else [],
        "generator": generator,
        "database": database,
        "seed": seed,
        "invocation": invocation,
        "errors": errors,
        "artifact_sha256": artifacts,
    }
    for section in (generator, database, seed):
        errors.extend(section.get("errors", []))
    errors.extend(generator.get("threshold_misses", []))
    try:
        load = Load(**generator.get("load", {}))
    except (TypeError, ValueError):
        errors.append("generator load plan is missing or invalid")
        load = None
    if not generator.get("commit") or not (
        generator.get("commit")
        == manifest.get("commit")
        == manifest.get("release")
        == invocation.get("commit")
    ):
        errors.append("stand release, manifest and generator commit must match")
    if (
        not invocation.get("command")
        or not invocation.get("packages")
        or not invocation.get("python")
    ):
        errors.append("record the exact invocation and generator tool versions")
    if invocation.get("mode") != report["mode"]:
        errors.append("invocation mode and report mode disagree")
    if not smoke and invocation.get("dirty", True):
        errors.append("acceptance requires a clean generator checkout")

    for name in ("config.toml", "uv.lock"):
        content(name)
    if (directory / "config.toml").is_file() and (
        vars(Load.read(directory / "config.toml")) != generator.get("load")
    ):
        errors.append("archived configuration and generator load plan disagree")
    if manifest.get("load") != generator.get("load"):
        errors.append("manifest and generator load plans disagree")
    if seed.get("accounts") != generator.get("load", {}).get("accounts"):
        errors.append("seed volume and load plan disagree")

    samples = read("samples.jsonl", lines=True)
    steady = [row for row in samples if row.get("phase") == "steady"]
    http = [row for row in steady if row.get("kind") == "http"]
    counts = Counter(
        "search" if row["operation"].startswith("search-") else row["operation"]
        for row in http
    )
    if any(not row["ok"] or not 200 <= row["status"] < 300 for row in http):
        errors.append("steady HTTP errors are present in raw samples")
    before_files = {
        path.name.removesuffix("-before.prom")
        for path in directory.glob("api-*-before.prom")
    }
    after_files = {
        path.name.removesuffix("-after.prom")
        for path in directory.glob("api-*-after.prom")
    }
    if not before_files or before_files != after_files:
        errors.append("paired raw API histogram snapshots are missing")
    else:
        before = {
            name: parse_snapshot(content(f"{name}-before.prom").decode())
            for name in before_files
        }
        after = {
            name: parse_snapshot(content(f"{name}-after.prom").decode())
            for name in after_files
        }
        measured_api, api_errors = server_latency(before, after, counts)
        errors.extend(api_errors)
        if measured_api != generator.get("api"):
            errors.append("API summary disagrees with raw histogram snapshots")
    if any(not math.isfinite(row["seconds"]) or row["seconds"] < 0 for row in http):
        errors.append("HTTP timing samples are invalid")
    for name, threshold in OPERATIONS.values():
        metric = generator.get("api", {}).get(name, {})
        count = counts[name]
        upper = metric.get("p95_bucket_upper_seconds")
        if (
            not count
            or metric.get("server_samples") != count
            or metric.get("client_samples") != count
        ):
            errors.append(
                f"{name}: raw, API and generator sample totals disagree or are missing"
            )
        if (
            metric.get("threshold_seconds") != threshold
            or not metric.get("within_threshold")
            or upper is None
            or not 0 <= upper <= threshold
        ):
            errors.append(
                f"{name}: server p95 exceeds {threshold}s or was not measured"
            )
    if not {"search-ru", "search-en"}.issubset({row["operation"] for row in http}):
        errors.append("both RU and EN search measurements are required")
    generator_samples = [row for row in steady if row.get("kind") == "generator"]
    sockets = [row["online"] for row in generator_samples]
    window = generator.get("steady", {})
    if load:
        duration = load.duration_seconds
        elapsed = window.get("elapsed_seconds", 0)
        if not duration <= elapsed <= duration + 0.25:
            errors.append(
                "the measured request window did not sustain the target schedule"
            )
        for group, count, rate in (
            (
                "reads",
                sum(counts[name] for name in ("feed", "card", "profile", "search")),
                load.reads_per_second,
            ),
            (
                "writes",
                sum(
                    counts[name] for name in ("reserve", "respond", "message", "signup")
                ),
                load.writes_per_second,
            ),
        ):
            achieved = generator.get("achieved_rates", {}).get(group, 0)
            if (
                count != duration * rate
                or elapsed <= 0
                or not math.isclose(achieved, count / elapsed)
            ):
                errors.append(
                    f"{group}: raw volume and achieved rate do not meet the plan"
                )
        if (
            not sockets
            or min(sockets) != load.connections
            or max(sockets) != load.connections
            or window.get("online_min") != load.connections
            or window.get("online_max") != load.connections
        ):
            errors.append("authenticated socket target was not maintained")
        lag = max(
            (row.get("scheduler_lag_seconds", math.inf) for row in generator_samples),
            default=math.inf,
        )
        if lag != window.get("scheduler_lag_max_seconds"):
            errors.append("generator scheduling lag disagrees with raw samples")
        if lag > MAX_SCHEDULER_LAG:
            errors.append("generator scheduling lag exceeds 250ms")
        if generator.get("warmup", {}).get("elapsed_seconds", 0) < load.warmup_seconds:
            errors.append("configured warm-up was not measured")

    delivery = generator.get("online_delivery", {})
    deliveries = [row for row in steady if row.get("kind") == "delivery"]
    delays = sorted(row["seconds"] for row in deliveries)
    if (
        not delays
        or any(not math.isfinite(delay) or delay < 0 for delay in delays)
        or len({row["client_id"] for row in deliveries}) != len(deliveries)
        or len(deliveries) != counts["message"]
        or delivery.get("delivered") != len(deliveries)
    ):
        errors.append("peer deliveries are missing or duplicated")
    else:
        p95 = delays[math.ceil(len(delays) * 0.95) - 1]
        if not 0 <= p95 <= DELIVERY_THRESHOLD or delivery.get("p95_seconds") != p95:
            errors.append(
                "online delivery p95 exceeds 1 second or disagrees with samples"
            )

    burst = read("burst.json")
    if isinstance(burst, dict):
        burst = []
    contenders = manifest.get("contenders", [])
    outcomes = Counter(row.get("result") for row in burst)
    if (
        not burst
        or not load
        or len(burst) != load.burst_users
        or len(contenders) != load.burst_users
        or len(set(contenders)) != len(contenders)
        or len({row["actor"] for row in burst}) != len(burst)
        or {row["actor"] for row in burst} != set(contenders)
        or len({row.get("idempotency_key") for row in burst}) != len(burst)
        or any(
            not row.get("idempotency_key")
            or row.get("status") != 200
            or row.get("result") not in ("registered", "queued", "full")
            or row.get("replay_status") != 200
            or not row.get("replay_match")
            or type(row.get("join_queue")) is not bool
            or (row.get("result") == "queued" and not row["join_queue"])
            or not 0 <= row["started"] <= row["finished"] <= BURST_THRESHOLD
            for row in burst
        )
    ):
        errors.append(
            "burst identities, responses, 3s limit or idempotent replays failed"
        )
    if (
        burst
        and max(row["started"] for row in burst) - min(row["started"] for row in burst)
        > 0.25
    ):
        errors.append("burst starts were not synchronized within 250ms")
    if (
        not manifest.get("capacity")
        or database.get("capacity") != manifest.get("capacity")
        or database.get("registered") != manifest.get("capacity")
        or database.get("interaction_rows") != outcomes["registered"]
        or database.get("registered") != outcomes["registered"]
        or database.get("queue_rows") != outcomes["queued"]
        or database.get("outcomes") != dict(outcomes)
    ):
        errors.append(
            "database registration/queue counts do not match burst outcomes and capacity"
        )
    probes = database.get("deadline_probes", [])
    if (
        not probes
        or not load
        or len(probes) != load.deadline_probes
        or len(manifest.get("probes", [])) != len(probes)
        or len({row.get("id") for row in probes}) != len(probes)
        or {row.get("id") for row in probes} != set(manifest.get("probes", []))
        or any(
            row.get("delay_seconds") is None
            or not 0 <= row["delay_seconds"] <= DEADLINE_THRESHOLD
            or row.get("status") != "expired"
            or not row.get("processed_at")
            or not row.get("due_at")
            or row["delay_seconds"]
            != (
                datetime.fromisoformat(row["processed_at"])
                - datetime.fromisoformat(row["due_at"])
            ).total_seconds()
            for row in probes
        )
    ):
        errors.append("deadline completion within 60 seconds was not demonstrated")
    errors.extend(
        prometheus_errors(
            read("prometheus.json"), window.get("start", 0), window.get("end", 0)
        )
    )
    containers = read("containers.jsonl", lines=True)
    postgres = read("postgres.jsonl", lines=True)
    services = {"api", "worker", "scheduler", "postgres", "redis", "centrifugo"}
    if {row.get("service") for row in containers} != services or any(
        not all(
            row.get(key) is not None
            for key in ("CPUPerc", "MemUsage", "BlockIO", "NetIO")
        )
        for row in containers
    ):
        errors.append(
            "container CPU, memory and IO are missing for required stand services"
        )
    if not postgres or any(
        not all(
            key in row
            for key in (
                "numbackends",
                "xact_commit",
                "xact_rollback",
                "blks_read",
                "blks_hit",
                "temp_bytes",
                "deadlocks",
            )
        )
        for row in postgres
    ):
        errors.append("PostgreSQL resource counters are missing")
    timelines = {
        service: [row for row in containers if row.get("service") == service]
        for service in services
    }
    timelines["postgres counters"] = postgres
    timelines["generator"] = generator_samples
    for name, records in timelines.items():
        times = sorted(
            datetime.fromisoformat(row["at"]).timestamp()
            if isinstance(row.get("at"), str)
            else float(row["at"])
            for row in records
        )
        if (
            len(times) < 2
            or not window.get("start")
            or not window.get("end")
            or any(not math.isfinite(value) for value in times)
            or times[0] > window["start"] + 15
            or times[-1] < window["end"] - 15
            or any(right - left > 15 for left, right in pairwise(times))
        ):
            errors.append(
                f"{name}: resource samples do not cover the measurement window"
            )
    if any(
        not all(
            math.isfinite(row.get(key, math.nan)) and row[key] >= 0
            for key in (
                "process_cpu_percent",
                "process_rss_bytes",
                "host_cpu_percent",
                "host_memory_available_bytes",
                "host_memory_total_bytes",
                "scheduler_lag_seconds",
            )
        )
        for row in timelines["generator"]
    ):
        errors.append("generator CPU, memory or scheduling observations are invalid")
    topology = (
        read("topology.json")
        if (directory / "topology.json").is_file() or not smoke
        else {}
    )
    report["topology"] = topology
    if not smoke:
        for key, value in TRIAL_TARGETS.items():
            if generator.get("load", {}).get(key) != value:
                errors.append(f"{key} must be {value} for acceptance")
        hosts = [topology.get(name, {}) for name in ("stand", "generator")]
        if (
            any(
                not isinstance(host, dict)
                or not all(host.get(key) for key in ("host", "cpu", "ram_bytes"))
                for host in hosts
            )
            or hosts[0].get("host") == hosts[1].get("host")
            or not topology.get("configuration")
        ):
            errors.append(
                "record separate hosts, CPU/RAM and the non-secret deployment configuration"
            )
        if errors and not topology.get("defect_issues"):
            errors.append("record separate issue links for measured acceptance defects")
    report["errors"] = sorted(set(errors))
    report["passed"] = not errors
    report["acceptance_met"] = not smoke and not errors
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--smoke", action="store_true")
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    try:
        report = evaluate(args.directory, smoke=args.smoke)
    except (
        ValueError,
        TypeError,
        KeyError,
        OSError,
        AttributeError,
        IndexError,
        StopIteration,
        OverflowError,
    ) as error:
        report = {
            "mode": "smoke" if args.smoke else "acceptance",
            "passed": False,
            "acceptance_met": False,
            "errors": [f"invalid evidence ({type(error).__name__})"],
        }
    args.directory.mkdir(parents=True, exist_ok=True)
    save(args.directory / "report.json", report)
    print(f"{report['mode']}: {'passed' if report['passed'] else 'failed'}")
    for error in report["errors"]:
        print(f"- {error}")
    return not report["passed"]


if __name__ == "__main__":
    raise SystemExit(main())
