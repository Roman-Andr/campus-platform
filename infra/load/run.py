"""Drive the Campus trial with Locust's HTTP sessions and separate burst."""

import argparse
import json
import math
import os
import shutil
import subprocess
import sys
from collections import Counter, defaultdict
from importlib.metadata import version
from pathlib import Path
from shlex import join
from time import monotonic, time
from urllib.parse import urlencode
from uuid import uuid4

import gevent
import psutil
from gevent.event import Event
from gevent.pool import Pool
from geventhttpclient.client import HTTPClientPool
from locust.contrib.fasthttp import FastHttpSession
from locust.env import Environment
from monitor import (
    generator_snapshot,
    prom_range,
    prometheus_errors,
    server_latency,
    snapshot,
)
from plan import (
    BURST_THRESHOLD,
    DELIVERY_THRESHOLD,
    GAP_SECONDS,
    MAX_SCHEDULER_LAG,
    READS,
    RESULTS,
    Load,
    save,
)
from realtime import OnlinePeers

HTTP_TIMEOUT = 8
READ_CONCURRENCY = 256
WRITE_CONCURRENCY = 64
MAX_BURST_START_SPREAD = 0.25
API = "/api/v1"


def percentile(values):
    if values:
        return sorted(values)[math.ceil(len(values) * 0.95) - 1]
    return None


class Trial:
    def __init__(self, args):
        self.output = args.output
        self.manifest = json.loads(args.manifest.read_text())
        self.load = Load(**self.manifest["load"])
        self.tokens = json.loads(args.tokens.read_text())
        contenders = self.manifest["contenders"]
        if len(contenders) != self.load.burst_users or len(set(contenders)) != len(
            contenders
        ):
            raise ValueError("burst requires the configured number of distinct users")
        self.api = os.environ["LOAD_API_URL"].rstrip("/")
        self.exporters = os.environ["LOAD_API_METRICS_URLS"].split()
        self.prometheus = os.environ["LOAD_PROMETHEUS_URL"]
        self.actors = list(self.manifest["reads"])
        self.clients = {}
        # Reuse the HTTP connections opened during socket setup. A separate
        # pool per student churns connections when select() cannot poll high
        # file descriptors alongside 1,500 WebSockets. Auth stays per session.
        self.transport = HTTPClientPool(
            concurrency=READ_CONCURRENCY + WRITE_CONCURRENCY,
            insecure=False,
            connection_timeout=HTTP_TIMEOUT,
            network_timeout=HTTP_TIMEOUT,
        )
        self.stats = Environment()
        self.stats.events.request.add_listener(self.on_request)
        self.phase = "setup"
        self.http = []
        self.generator = []
        self.errors = []
        self.threshold_misses = []
        self.summary = {"commit": self.manifest["commit"], "load": vars(self.load)}
        self.online = OnlinePeers(
            self.client,
            os.environ["LOAD_WEBSOCKET_URL"],
            self.manifest["pairs"],
            self.log,
        )

    def log(self, kind, **values):
        self.raw.write(json.dumps({"kind": kind, "phase": self.phase, **values}) + "\n")

    def on_request(self, name, response_time, response, exception, **kwargs):
        status = response.status_code if response is not None else 0
        sample = {
            "operation": name,
            "seconds": response_time / 1000,
            "status": status,
            "ok": exception is None,
        }
        self.log("http", **sample)
        if self.phase == "steady":
            self.http.append(sample)
        elif self.phase == "warmup" and exception is not None:
            self.errors.append(f"warm-up {name}: HTTP {status}")

    def client(self, actor):
        if actor not in self.clients:
            client = FastHttpSession(
                self.api + API,
                self.stats.events.request,
                None,
                client_pool=self.transport,
                insecure=False,
                connection_timeout=HTTP_TIMEOUT,
                network_timeout=HTTP_TIMEOUT,
                max_retries=0,
            )
            client.headers = {
                "Authorization": f"Bearer {self.tokens[actor]}",
                "X-Client-Platform": "android",
                "X-Client-Version": "0.2.0",
            }
            self.clients[actor] = client
        return self.clients[actor]

    def request(self, actor, method, path, operation, **kwargs):
        headers = {**self.client(actor).headers, **kwargs.pop("headers", {})}
        return self.client(actor).request(
            method,
            path,
            name=operation,
            headers=headers,
            catch_response=True,
            **kwargs,
        )

    def close_http(self):
        if self.transport is not None:
            self.transport.close()
            self.transport = None
        else:
            for client in self.clients.values():
                client.client.close()
        self.clients.clear()

    def read(self, index):
        operation = READS[index % len(READS)]
        actor = self.actors[index % len(self.actors)]
        card = self.manifest["reads"][actor]
        path, query, locale = "/listings", {}, "en"
        if operation == "card":
            path += f"/{card}"
        elif operation == "profile":
            # Adjacent IDs can be different cities. Public profile visibility
            # stays under the normal account and privacy checks.
            path = "/users/" + self.actors[(index + 1) % len(self.actors)]
        elif operation.startswith("search"):
            locale = operation[-2:]
            query["q"] = {"ru": "велосипед", "en": "bicycle"}[locale]
        with self.request(
            actor,
            "GET",
            path + ("?" + urlencode(query) if query else ""),
            operation,
            headers={"Accept-Language": locale},
        ) as response:
            if response.status_code != 200:
                response.failure("unexpected read status")
            elif query and card not in {
                item["id"] for item in response.json()["items"]
            }:
                response.failure("the seeded search result is missing")

    def write(self, index):
        example = self.manifest["writes"][index]
        operation, actor, target = (
            example[key] for key in ("operation", "actor", "target")
        )
        key = str(uuid4())
        headers = {"Idempotency-Key": key}
        expected, body = 201, None
        if operation == "message":
            path = f"/chats/{target}/messages"
            body = {"client_id": key, "text": "Synthetic online delivery probe"}
            if self.phase == "steady":
                self.online.pending[key] = (example["peer"], actor, monotonic())
        else:
            action = {
                "reserve": "reservations",
                "respond": "responses",
                "signup": "signup",
            }
            path = f"/listings/{target}/{action[operation]}"
            if operation == "signup":
                expected, body = 200, {"join_queue": False}
        with self.request(
            actor, "POST", path, operation, headers=headers, json=body
        ) as response:
            if response.status_code != expected:
                response.failure("unexpected write status")
            elif (
                operation == "signup" and response.json().get("result") != "registered"
            ):
                response.failure(
                    "the dedicated signup fixture did not register the actor"
                )

    def pace(self, pool, start, duration, rate, operation, offset):
        for index in range(duration * rate):
            due = start + index / rate
            gevent.sleep(max(0, due - monotonic()))
            pool.spawn(self.dispatch, operation, offset + index, due)

    def dispatch(self, operation, index, due):
        # Include the time waiting for the new greenlet to actually run.
        self.lag = max(self.lag, monotonic() - due)
        try:
            operation(index)
        except Exception as error:  # noqa: BLE001 - retain sanitized trial evidence
            self.errors.append(
                f"{self.phase} {operation.__name__} aborted ({type(error).__name__})"
            )

    def collect(self):
        process = psutil.Process()
        while True:
            record = generator_snapshot(process, len(self.online.active), self.lag)
            self.generator.append(record)
            self.log("generator", **record)
            self.lag = 0
            gevent.sleep(1)

    def run_phase(self, phase, duration, offset=0):
        self.phase = phase
        first_sample = len(self.generator)
        self.lag = 0
        monitor = gevent.spawn(self.collect)
        pools = [Pool(READ_CONCURRENCY), Pool(WRITE_CONCURRENCY)]
        start = monotonic()
        start_wall = time()
        try:
            pacing = [
                gevent.spawn(
                    self.pace,
                    pools[0],
                    start,
                    duration,
                    self.load.reads_per_second,
                    self.read,
                    offset * self.load.reads_per_second,
                ),
                gevent.spawn(
                    self.pace,
                    pools[1],
                    start,
                    duration,
                    self.load.writes_per_second,
                    self.write,
                    offset * self.load.writes_per_second,
                ),
            ]
            gevent.joinall(pacing, raise_error=True)
            gevent.sleep(max(0, start + duration - monotonic()))
            for pool in pools:
                pool.join(raise_error=True)
            drained = monotonic()
            if phase == "steady":
                gevent.sleep(2)
        finally:
            monitor.kill()
        measured = self.generator[first_sample:]
        return {
            "start": start_wall,
            "end": start_wall + duration,
            "elapsed_seconds": drained - start,
            "online_min": min(row["online"] for row in measured),
            "online_max": max(row["online"] for row in measured),
            "scheduler_lag_max_seconds": max(
                row["scheduler_lag_seconds"] for row in measured
            ),
        }

    def signup(self, actor, path, key, body, phase):
        with self.request(
            actor,
            "POST",
            path,
            phase,
            headers={"Idempotency-Key": key},
            json=body,
        ) as response:
            if response.status_code == 200:
                data = response.json()
                if data.get("result") in RESULTS:
                    return 200, data
            response.failure("invalid burst response")
            return response.status_code, {}

    def burst(self):
        actors = self.manifest["contenders"]
        card = f"/listings/{self.manifest['peak']}"
        path = f"{card}/signup"
        rows = []
        self.phase = "burst-setup"
        pool = Pool(50)

        def warm_connection(actor):
            with self.request(actor, "GET", card, "peak-card") as response:
                if (
                    response.status_code != 200
                    or response.json()["title"] != "Synthetic peak registration event"
                ):
                    raise RuntimeError(
                        f"peak fixture verification failed, HTTP {response.status_code}"
                    )

        warmups = [pool.spawn(warm_connection, actor) for actor in actors]
        gevent.joinall(warmups, raise_error=True)
        gate = Event()
        ready = Counter()
        self.phase = "burst"

        def attempt(index, actor):
            key = str(uuid4())
            body = {"join_queue": index % 2 == 0}
            ready["users"] += 1
            gate.wait()
            started = monotonic()
            status, response = self.signup(actor, path, key, body, "burst")
            rows.append(
                {
                    "actor": actor,
                    "started": started - released,
                    "finished": monotonic() - released,
                    "status": status,
                    "result": response.get("result"),
                    "idempotency_key": key,
                    "join_queue": body["join_queue"],
                    "replay_match": False,
                }
            )
            return rows[-1], key, body, response

        jobs = [
            gevent.spawn(attempt, index, actor) for index, actor in enumerate(actors)
        ]
        gevent.sleep(0)
        if ready["users"] != len(actors):
            gevent.killall(jobs)
            raise RuntimeError("burst barrier did not see all contenders")
        released = monotonic()
        gate.set()
        gevent.joinall(jobs, raise_error=True)
        save(self.output / "burst.json", rows)
        self.phase = "replay"

        def replay(value):
            row, key, body, original = value
            status, repeated = self.signup(row["actor"], path, key, body, "replay")
            row["replay_status"] = status
            row["replay_match"] = (
                bool(original) and status == row["status"] and repeated == original
            )

        replays = [pool.spawn(replay, job.value) for job in jobs]
        gevent.joinall(replays, raise_error=True)
        save(self.output / "burst.json", rows)
        spread = max(row["started"] for row in rows) - min(
            row["started"] for row in rows
        )
        latest = max(row["finished"] for row in rows)
        self.summary["burst"] = {
            "attempts": len(rows),
            "start_spread_seconds": spread,
            "last_answer_seconds": latest,
            "outcomes": dict(Counter(row["result"] for row in rows)),
        }
        if (
            spread > MAX_BURST_START_SPREAD
            or len(rows) != self.load.burst_users
            or any(not row["replay_match"] for row in rows)
        ):
            self.errors.append(
                "burst synchronization, response semantics, or idempotent replay failed"
            )
        if latest > BURST_THRESHOLD:
            self.threshold_misses.append("burst did not finish within 3 seconds")

    def summarize(self, window, before, after):
        counts = Counter()
        timing = defaultdict(list)
        for sample in self.http:
            operation = sample["operation"]
            counts["search" if operation.startswith("search") else operation] += 1
            timing[operation].append(sample["seconds"])
            if not sample["ok"]:
                self.errors.append(f"{operation} failed, HTTP {sample['status']}")
        totals = {
            "reads": sum(
                counts[name] for name in ("feed", "card", "profile", "search")
            ),
            "writes": sum(
                counts[name] for name in ("reserve", "respond", "message", "signup")
            ),
        }
        rates = {
            name: count / window["elapsed_seconds"] for name, count in totals.items()
        }
        check_rates = (
            totals["reads"] == self.load.duration_seconds * self.load.reads_per_second
            and totals["writes"]
            == self.load.duration_seconds * self.load.writes_per_second
            and window["elapsed_seconds"] <= self.load.duration_seconds + 0.25
            and timing["search-ru"]
            and timing["search-en"]
        )
        if not check_rates or window["scheduler_lag_max_seconds"] > MAX_SCHEDULER_LAG:
            self.errors.append(
                "the generator did not sustain the configured request schedule"
            )
        if (
            window["online_min"] != self.load.connections
            or len(self.online.active) != self.load.connections
        ):
            self.errors.append(
                "the requested number of authenticated subscriptions did not hold"
            )
        self.errors.extend(self.online.errors)
        latencies, errors = server_latency(before, after, counts)
        self.errors.extend(errors)
        slow = [name for name, row in latencies.items() if not row["within_threshold"]]
        if slow:
            self.threshold_misses.append(
                "server p95 thresholds exceeded or unmeasured: " + ", ".join(slow)
            )
        delivery = percentile(self.online.deliveries.values())
        if len(self.online.deliveries) != counts["message"] or delivery is None:
            self.errors.append("peer deliveries are missing")
        elif delivery > DELIVERY_THRESHOLD:
            self.threshold_misses.append("peer delivery p95 is above 1 second")
        self.summary.update(
            achieved_rates=rates,
            steady=window,
            api=latencies,
            client_p95_seconds={
                name: percentile(values) for name, values in timing.items()
            },
            online_delivery={
                "delivered": len(self.online.deliveries),
                "p95_seconds": delivery,
            },
        )

    def run(self):
        start = self.manifest["start"]
        self.online.start()
        warmup_start = start - self.load.warmup_seconds - GAP_SECONDS
        if time() >= warmup_start:
            raise RuntimeError("socket setup missed the planned warm-up start")
        gevent.sleep(max(0, warmup_start - time()))
        self.summary["warmup"] = self.run_phase("warmup", self.load.warmup_seconds)
        before = snapshot(self.exporters, self.output, "before")
        if time() >= start:
            raise RuntimeError("the warm-up did not drain before measurement start")
        gevent.sleep(max(0, start - time()))
        window = self.run_phase(
            "steady", self.load.duration_seconds, self.load.warmup_seconds
        )
        after = snapshot(self.exporters, self.output, "after")
        self.summarize(window, before, after)
        self.online.close()
        # Each contender must warm and retain its own connection before
        # the burst barrier, even if it also took part in steady traffic.
        self.close_http()
        self.burst()
        metrics = prom_range(self.prometheus, window["start"], window["end"])
        save(self.output / "prometheus.json", metrics)
        self.errors.extend(prometheus_errors(metrics, window["start"], window["end"]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dedicated-stand", action="store_true", required=True)
    parser.add_argument("--manifest", type=Path, required=True)
    parser.add_argument("--tokens", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--smoke", action="store_true")
    args = parser.parse_args()
    if args.tokens.stat().st_mode & 0o077 or args.tokens.resolve().is_relative_to(
        args.output.resolve()
    ):
        parser.error(
            "token bundle must have mode 0600 and live outside the artifact directory"
        )
    args.output.mkdir(parents=True, exist_ok=True)
    source = Path(__file__).resolve().parent
    invocation = {
        "command": join(
            [
                "uv",
                "run",
                "--project",
                str(source),
                "--locked",
                "python",
                str(source / "run.py"),
                *sys.argv[1:],
            ]
        ),
        "working_directory": os.getcwd(),
        "commit": subprocess.check_output(
            ["git", "rev-parse", "HEAD"], cwd=source, text=True
        ).strip(),
        "ref": subprocess.check_output(
            ["git", "describe", "--always", "--tags"], cwd=source, text=True
        ).strip(),
        "dirty": bool(
            subprocess.check_output(
                ["git", "status", "--porcelain"],
                cwd=source.parent.parent,
                text=True,
            ).strip()
        ),
        "python": sys.version,
        "generator_resources": {
            "logical_cpus": psutil.cpu_count(),
            "memory_total_bytes": psutil.virtual_memory().total,
        },
        "packages": {
            name: version(name)
            for name in ("locust", "gevent", "psutil", "websocket-client")
        },
        "mode": "smoke" if args.smoke else "acceptance",
    }
    save(args.output / "invocation.json", invocation)
    shutil.copyfile(source / "uv.lock", args.output / "uv.lock")
    if args.manifest.resolve() != (args.output / "manifest.json").resolve():
        shutil.copyfile(args.manifest, args.output / "manifest.json")
    trial = Trial(args)
    (args.output / "config.toml").write_text(
        "[load]\n"
        + "".join(f"{key} = {value}\n" for key, value in vars(trial.load).items())
    )
    if invocation["commit"] != trial.manifest["commit"]:
        trial.errors.append("stand and generator commits differ")
    if invocation["dirty"] and not args.smoke:
        trial.errors.append("acceptance requires a clean load generator checkout")
    with (args.output / "samples.jsonl").open("w", buffering=1) as trial.raw:
        try:
            trial.run()
        except RuntimeError as error:
            trial.errors.append(str(error))
        except Exception as error:  # noqa: BLE001 - retain sanitized trial evidence
            # HTTP and WS exceptions can include request details.
            trial.errors.append(f"trial aborted: {type(error).__name__}")
        finally:
            trial.online.close()
            trial.close_http()
    trial.summary["errors"] = sorted(set(trial.errors))
    trial.summary["threshold_misses"] = sorted(set(trial.threshold_misses))
    save(args.output / "generator.json", trial.summary)
    print(json.dumps(trial.summary, indent=2))
    return bool(trial.errors or trial.threshold_misses)


if __name__ == "__main__":
    raise SystemExit(main())
