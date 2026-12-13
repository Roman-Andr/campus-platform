import hashlib
import json
import math
import subprocess
import sys
from collections import Counter
from dataclasses import replace
from pathlib import Path

import pytest
from monitor import (
    OPERATIONS,
    PROM_QUERIES,
    parse_snapshot,
    prometheus_errors,
    server_latency,
)
from plan import READS, WRITES, Load, save, write_schedule
from report import evaluate

SOURCE = Path(__file__).resolve().parents[1]


def histogram(counts, uptime):
    lines = [f"campus_process_uptime_seconds {uptime}"]
    for (method, route, tag), (operation, _) in OPERATIONS.items():
        for bound in (0.15, 0.3, 0.8, math.inf):
            labels = {
                "method": method,
                "route": "/api/v1" + route,
                "operation": tag,
                "status": "200",
                "le": str(bound),
            }
            label = ",".join(f'{key}="{value}"' for key, value in labels.items())
            lines.append(
                f"campus_http_request_duration_seconds_bucket{{{label}}} {counts[operation]}"
            )
    return "\n".join(lines) + "\n"


@pytest.fixture
def evidence(tmp_path):
    load = Load.read(SOURCE / "smoke.toml")
    started = 1_800_000_000
    elapsed = load.duration_seconds + 0.05
    samples = []
    for operations, rate in (
        (READS, load.reads_per_second),
        (WRITES, load.writes_per_second),
    ):
        for index in range(load.duration_seconds * rate):
            samples.append(
                {
                    "kind": "http",
                    "phase": "steady",
                    "operation": operations[index % len(operations)],
                    "seconds": 0.01,
                    "status": 200,
                    "ok": True,
                }
            )
    counts = Counter(
        "search" if row["operation"].startswith("search-") else row["operation"]
        for row in samples
    )
    for index in range(counts["message"]):
        samples.append(
            {
                "kind": "delivery",
                "phase": "steady",
                "client_id": f"message-{index}",
                "seconds": 0.1,
            }
        )
    containers, postgres = [], []
    for second in range(0, load.duration_seconds + 1, 5):
        at = started + second
        samples.append(
            {
                "kind": "generator",
                "phase": "steady",
                "at": at,
                "online": load.connections,
                "scheduler_lag_seconds": 0,
                "process_cpu_percent": 1,
                "process_rss_bytes": 1024,
                "host_cpu_percent": 1,
                "host_memory_available_bytes": 1024,
                "host_memory_total_bytes": 2048,
            }
        )
        for service in (
            "api",
            "worker",
            "scheduler",
            "postgres",
            "redis",
            "centrifugo",
        ):
            containers.append(
                {
                    "at": at,
                    "service": service,
                    "CPUPerc": "1%",
                    "MemUsage": "1MiB / 1GiB",
                    "BlockIO": "0B / 0B",
                    "NetIO": "1kB / 1kB",
                }
            )
        postgres.append(
            {
                "at": at,
                **dict.fromkeys(
                    (
                        "numbackends",
                        "xact_commit",
                        "xact_rollback",
                        "blks_read",
                        "blks_hit",
                        "temp_bytes",
                        "deadlocks",
                    ),
                    1,
                ),
            }
        )
    for name, rows in (
        ("samples.jsonl", samples),
        ("containers.jsonl", containers),
        ("postgres.jsonl", postgres),
    ):
        (tmp_path / name).write_text("".join(json.dumps(row) + "\n" for row in rows))
    before, after = histogram(Counter(), 100), histogram(counts, 200)
    (tmp_path / "api-0-before.prom").write_text(before)
    (tmp_path / "api-0-after.prom").write_text(after)
    api, errors = server_latency(
        {0: parse_snapshot(before)}, {0: parse_snapshot(after)}, counts
    )
    assert not errors
    save(
        tmp_path / "generator.json",
        {
            "load": vars(load),
            "commit": "a" * 40,
            "errors": [],
            "threshold_misses": [],
            "api": api,
            "achieved_rates": {
                "reads": load.duration_seconds * load.reads_per_second / elapsed,
                "writes": load.duration_seconds * load.writes_per_second / elapsed,
            },
            "steady": {
                "start": started,
                "end": started + load.duration_seconds,
                "elapsed_seconds": elapsed,
                "online_min": load.connections,
                "online_max": load.connections,
                "scheduler_lag_max_seconds": 0,
            },
            "warmup": {"elapsed_seconds": load.warmup_seconds},
            "online_delivery": {"delivered": counts["message"], "p95_seconds": 0.1},
        },
    )
    contenders = [f"student-{i}" for i in range(load.burst_users)]
    burst = [
        {
            "actor": actor,
            "idempotency_key": f"attempt-{i}",
            "join_queue": i % 2 == 0,
            "status": 200,
            "replay_status": 200,
            "replay_match": True,
            "result": "registered" if i < 3 else ("queued" if i % 2 == 0 else "full"),
            "started": 0.001 * i,
            "finished": 0.1,
        }
        for i, actor in enumerate(contenders)
    ]
    save(tmp_path / "burst.json", burst)
    save(
        tmp_path / "manifest.json",
        {
            "load": vars(load),
            "commit": "a" * 40,
            "release": "a" * 40,
            "capacity": 3,
            "contenders": contenders,
            "probes": ["probe-1", "probe-2"],
        },
    )
    save(
        tmp_path / "database.json",
        {
            "errors": [],
            "capacity": 3,
            "registered": 3,
            "interaction_rows": 3,
            "queue_rows": 2,
            "outcomes": dict(Counter(row["result"] for row in burst)),
            "deadline_probes": [
                {
                    "id": f"probe-{i + 1}",
                    "due_at": "2026-12-11T00:00:00+00:00",
                    "processed_at": "2026-12-11T00:00:01+00:00",
                    "delay_seconds": 1,
                    "status": "expired",
                }
                for i in range(load.deadline_probes)
            ],
        },
    )
    save(tmp_path / "seed.json", {"accounts": load.accounts})
    save(
        tmp_path / "invocation.json",
        {
            "command": "uv run --project infra/load --locked python infra/load/run.py --smoke",
            "commit": "a" * 40,
            "python": "3.12",
            "packages": {"locust": "2.48"},
            "mode": "smoke",
            "dirty": False,
        },
    )
    prom = {
        name: [
            {
                "metric": {},
                "values": [
                    [started + i, "0"] for i in range(0, load.duration_seconds + 1, 5)
                ],
            }
        ]
        for name in PROM_QUERIES
    }
    prom["health"] = [
        {
            "metric": {"job": job, "instance": job + "-1"},
            "values": [
                [started + i, "1"] for i in range(0, load.duration_seconds + 1, 5)
            ],
        }
        for job in ("campus-api", "campus-worker", "campus-scheduler")
    ]
    prom["task_executions"][0]["metric"] = {
        "job": "campus-worker",
        "instance": "campus-worker-1",
        "task": "campus.deadlines.process_due",
        "status": "success",
    }
    save(tmp_path / "prometheus.json", prom)
    (tmp_path / "config.toml").write_text(
        "[load]\n" + "".join(f"{key} = {value}\n" for key, value in vars(load).items())
    )
    (tmp_path / "uv.lock").write_bytes((SOURCE / "uv.lock").read_bytes())
    return tmp_path


def change(directory, filename, mutate):
    data = json.loads((directory / filename).read_text())
    mutate(data)
    save(directory / filename, data)


def test_valid_smoke_is_not_acceptance(evidence):
    report = evaluate(evidence, smoke=True)
    assert report["passed"], report["errors"]
    assert not report["acceptance_met"]
    assert set(report["artifact_sha256"]) == {
        "generator.json",
        "database.json",
        "seed.json",
        "manifest.json",
        "invocation.json",
        "config.toml",
        "uv.lock",
        "samples.jsonl",
        "api-0-before.prom",
        "api-0-after.prom",
        "burst.json",
        "prometheus.json",
        "containers.jsonl",
        "postgres.jsonl",
    }
    for name, digest in report["artifact_sha256"].items():
        assert hashlib.sha256((evidence / name).read_bytes()).hexdigest() == digest


def test_reduced_load_cannot_pass_acceptance(evidence):
    report = evaluate(evidence)
    assert not report["passed"]
    assert not report["acceptance_met"]
    assert "accounts must be 5000 for acceptance" in report["errors"]


@pytest.mark.parametrize(
    "filename",
    [
        "generator.json",
        "database.json",
        "manifest.json",
        "invocation.json",
        "burst.json",
        "prometheus.json",
        "samples.jsonl",
        "api-0-after.prom",
        "containers.jsonl",
        "postgres.jsonl",
        "config.toml",
        "uv.lock",
    ],
)
def test_missing_evidence_fails(evidence, filename):
    (evidence / filename).unlink()
    report = evaluate(evidence, smoke=True)
    assert not report["passed"]
    assert report["errors"]


@pytest.mark.parametrize(
    ("filename", "mutate", "message"),
    [
        (
            "generator.json",
            lambda row: row["threshold_misses"].append("slow writes"),
            "slow writes",
        ),
        (
            "generator.json",
            lambda row: row["api"]["feed"].update(within_threshold=False),
            "server p95",
        ),
        (
            "generator.json",
            lambda row: row["steady"].update(elapsed_seconds=110),
            "request window",
        ),
        (
            "generator.json",
            lambda row: row["steady"].update(online_min=0),
            "socket target",
        ),
        (
            "manifest.json",
            lambda row: row.update(release="wrong-commit"),
            "commit must match",
        ),
        (
            "burst.json",
            lambda rows: rows[0].update(replay_match=False),
            "idempotent replays",
        ),
        (
            "burst.json",
            lambda rows: rows[0].update(actor=rows[1]["actor"]),
            "burst identities",
        ),
        (
            "burst.json",
            lambda rows: rows[0].update(idempotency_key=rows[1]["idempotency_key"]),
            "burst identities",
        ),
        ("burst.json", lambda rows: rows[0].update(finished=3.01), "3s limit"),
        (
            "burst.json",
            lambda rows: rows[0].update(started=0.3, finished=0.5),
            "synchronized",
        ),
        (
            "database.json",
            lambda row: row.update(interaction_rows=4),
            "database registration",
        ),
        (
            "database.json",
            lambda row: row["deadline_probes"][0].update(delay_seconds=61),
            "deadline completion",
        ),
        (
            "database.json",
            lambda row: row["deadline_probes"][0].update(
                processed_at="2026-12-11T00:01:02+00:00"
            ),
            "deadline completion",
        ),
        (
            "database.json",
            lambda row: row["deadline_probes"][0].update(id="wrong-probe"),
            "deadline completion",
        ),
        ("prometheus.json", lambda row: row.update(redis_queue=[]), "redis_queue"),
        (
            "prometheus.json",
            lambda row: row["task_executions"][0]["metric"].update(instance="other"),
            "task_executions does not cover all worker samples",
        ),
        (
            "prometheus.json",
            lambda row: row["health"][0].update(values=[[1, "0"]]),
            "down process",
        ),
        (
            "prometheus.json",
            lambda row: row["deadline_overdue"][0].update(values=[[1, "NaN"]]),
            "deadlines are overdue",
        ),
    ],
)
def test_inconsistent_evidence_fails(evidence, filename, mutate, message):
    change(evidence, filename, mutate)
    report = evaluate(evidence, smoke=True)
    assert not report["passed"]
    assert any(message in error for error in report["errors"]), report["errors"]


def test_repeated_identity_cannot_fill_the_burst(evidence):
    change(evidence, "manifest.json", lambda row: row["contenders"].pop())
    change(evidence, "burst.json", lambda rows: rows[-1].update(actor=rows[0]["actor"]))
    report = evaluate(evidence, smoke=True)
    assert not report["passed"]
    assert any("burst identities" in error for error in report["errors"])


def test_stale_prometheus_samples_fail(evidence):
    change(
        evidence,
        "prometheus.json",
        lambda row: row["queue_age"][0].update(values=[[1, "0"], [6, "0"]]),
    )
    report = evaluate(evidence, smoke=True)
    assert not report["passed"]
    assert any("queue_age does not cover" in error for error in report["errors"])


@pytest.mark.parametrize(
    "gap",
    [slice(0, 0), slice(0, 5), slice(5, 6), slice(5, 9), slice(-5, None)],
    ids=["complete", "late-first-sample", "one-gap", "interrupted", "missing-end"],
)
def test_rare_task_requires_a_measured_zero_baseline_and_continuous_series(
    evidence, gap
):
    def add_rare_task(metrics):
        rows = metrics["task_executions"]
        values = [[at, str(int(i >= 8))] for i, (at, _) in enumerate(rows[0]["values"])]
        del values[gap]
        rows.append(
            {
                "metric": {**rows[0]["metric"], "task": "campus.clubs.mark_inactive"},
                "values": values,
            }
        )

    change(evidence, "prometheus.json", add_rare_task)
    report = evaluate(evidence, smoke=True)
    if gap == slice(0, 0):
        assert report["passed"], report["errors"]
    else:
        assert not report["passed"]
        assert any(
            "task_executions does not cover" in error for error in report["errors"]
        )


def test_cli_slo_violation_exits_nonzero(evidence):
    change(
        evidence,
        "generator.json",
        lambda row: row["threshold_misses"].append("slow writes"),
    )
    result = subprocess.run(
        [sys.executable, str(SOURCE / "report.py"), "--smoke", str(evidence)],
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 1
    assert "slow writes" in result.stdout


def test_queued_outcome_requires_queue_opt_in(evidence):
    change(evidence, "burst.json", lambda rows: rows[4].update(join_queue=False))
    report = evaluate(evidence, smoke=True)
    assert not report["passed"]
    assert any("burst identities" in error for error in report["errors"])


def test_api_summary_is_recomputed(evidence):
    path = evidence / "api-0-after.prom"
    path.write_text(
        path.read_text().replace(
            'method="GET",route="/api/v1/listings",operation="default",status="200",le="0.15"} 143',
            'method="GET",route="/api/v1/listings",operation="default",status="200",le="0.15"} 0',
        )
    )
    report = evaluate(evidence, smoke=True)
    assert not report["passed"]
    assert "API summary disagrees with raw histogram snapshots" in report["errors"]


def test_stale_resource_samples_fail(evidence):
    rows = [
        json.loads(line)
        for line in (evidence / "containers.jsonl").read_text().splitlines()
    ]
    for row in rows:
        row["at"] -= 300
    (evidence / "containers.jsonl").write_text(
        "".join(json.dumps(row) + "\n" for row in rows)
    )
    report = evaluate(evidence, smoke=True)
    assert not report["passed"]
    assert any("resource samples do not cover" in error for error in report["errors"])


def test_generator_lag_cannot_be_hidden_by_the_summary(evidence):
    path = evidence / "samples.jsonl"
    rows = [json.loads(line) for line in path.read_text().splitlines()]
    sample = next(row for row in rows if row["kind"] == "generator")
    sample["scheduler_lag_seconds"] = 0.251
    path.write_text("".join(json.dumps(row) + "\n" for row in rows))
    report = evaluate(evidence, smoke=True)
    assert not report["passed"]
    assert "generator scheduling lag disagrees with raw samples" in report["errors"]
    assert "generator scheduling lag exceeds 250ms" in report["errors"]


@pytest.mark.parametrize(
    "invalid", ["{", "[]", '{"load": null}', '{"load": {"accounts": "5000"}}']
)
def test_cli_emits_failed_report_for_invalid_json(evidence, invalid):
    (evidence / "generator.json").write_text(invalid)
    result = subprocess.run(
        [sys.executable, str(SOURCE / "report.py"), "--smoke", str(evidence)],
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 1
    report = json.loads((evidence / "report.json").read_text())
    assert not report["passed"]
    assert not report["acceptance_met"]
    assert any(
        "invalid evidence" in error or "load plan is missing or invalid" in error
        for error in report["errors"]
    )


def test_cli_missing_run_is_explicitly_not_measured(tmp_path):
    result = subprocess.run(
        [sys.executable, str(SOURCE / "report.py"), str(tmp_path)],
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 1
    report = json.loads((tmp_path / "report.json").read_text())
    assert not report["acceptance_met"]
    assert any("not measured" in error for error in report["errors"])


@pytest.mark.parametrize(
    "patch",
    [
        {"accounts": True},
        {"connections": 3},
        {"connections": 100},
        {"burst_users": 64},
        {"duration_seconds": 20},
        {"reads_per_second": 0},
    ],
)
def test_invalid_plan_is_rejected(patch):
    with pytest.raises(ValueError):
        replace(Load.read(SOURCE / "smoke.toml"), **patch)


def test_write_schedule_has_unique_indices_and_all_operations():
    load = Load.read(SOURCE / "trial.toml")
    schedule = list(write_schedule(load))
    assert (
        len(schedule)
        == (load.warmup_seconds + load.duration_seconds) * load.writes_per_second
    )
    assert {kind for kind, _ in schedule} == set(WRITES)
    assert len({writer for _, writer in schedule}) == load.connections // 2


def test_empty_prometheus_is_not_healthy():
    errors = prometheus_errors({}, 0, 95)
    assert len(errors) >= len(PROM_QUERIES)
