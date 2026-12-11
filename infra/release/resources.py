#!/usr/bin/env python3
import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import hashlib
import http.client
import json
import math
import os
from pathlib import Path
import platform
import socket
import statistics
import subprocess
import time
from urllib.parse import quote, urlsplit

import demo
import stand

SERVICES = (
    "api",
    "worker",
    "scheduler",
    "postgres",
    "redis",
    "centrifugo",
    "rustfs",
    "caddy",
    "mailpit",
)


class UnixConnection(http.client.HTTPConnection):
    def __init__(self, path):
        super().__init__("localhost", timeout=15)
        self.path = path

    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(self.path)


class Engine:
    def __init__(self):
        address = urlsplit(os.environ.get("DOCKER_HOST", "unix:///var/run/docker.sock"))
        if address.scheme != "unix":
            raise ValueError("Set DOCKER_HOST to the local engine's Unix socket")
        self.path = address.path

    def get(self, path):
        connection = UnixConnection(self.path)
        try:
            connection.request("GET", path)
            response = connection.getresponse()
            payload = response.read()
            if response.status != 200:
                raise RuntimeError(f"Engine {path}: HTTP {response.status}")
            return json.loads(payload)
        finally:
            connection.close()


def container_state(engine, identifier):
    info = engine.get(f"/containers/{identifier}/json")
    membership = Path(f"/proc/{info['State']['Pid']}/cgroup").read_text().splitlines()
    unified = next((line[3:] for line in membership if line.startswith("0::")), None)
    if unified is None:
        raise ValueError("Resource capture requires a local cgroup v2 engine")
    cgroup = Path("/sys/fs/cgroup") / unified.lstrip("/")
    return {
        "id": info["Id"],
        "cgroup_path": str(cgroup),
        "image_id": info["Image"],
        "configured_image": info["Config"]["Image"],
        "started_at": info["State"]["StartedAt"],
        "status": info["State"]["Status"],
        "oom_killed": info["State"]["OOMKilled"],
        "restart_count": info["RestartCount"],
        "limits": {
            key: info["HostConfig"].get(key)
            for key in (
                "Memory",
                "NanoCpus",
                "CpuQuota",
                "CpuPeriod",
                "CpusetCpus",
            )
        },
    }


def host_state():
    memory = {}
    for line in Path("/proc/meminfo").read_text().splitlines():
        key, value = line.split(":", 1)
        if key in ("MemTotal", "MemAvailable", "SwapTotal", "SwapFree"):
            memory[key + "_bytes"] = int(value.split()[0]) * 1024
    return {"memory": memory, "load_average": list(os.getloadavg())}


def sample(engine, service, state, phase, cycle):
    raw = engine.get(f"/containers/{state['id']}/stats?stream=false")
    cgroup = Path(state["cgroup_path"])
    return {
        "phase": phase,
        "cycle": cycle,
        "service": service,
        "at": raw["read"],
        "monotonic_ns": time.monotonic_ns(),
        "cpu_total_ns": raw["cpu_stats"]["cpu_usage"]["total_usage"],
        "system_cpu_total_ns": raw["cpu_stats"].get("system_cpu_usage"),
        "online_cpus": raw["cpu_stats"].get("online_cpus"),
        "engine_memory_usage_bytes": raw["memory_stats"]["usage"],
        "memory_usage_bytes": int((cgroup / "memory.current").read_text()),
        "memory_swap_bytes": int((cgroup / "memory.swap.current").read_text()),
        "memory_limit_bytes": raw["memory_stats"]["limit"],
        "pids": raw["pids_stats"].get("current"),
    }


def summarize(rows):
    result = {}
    for phase in ("idle", "load"):
        cycles = sorted({row["cycle"] for row in rows if row["phase"] == phase})
        totals, swap_totals, footprints = [], [], []
        for cycle in cycles:
            batch = [
                row for row in rows if row["phase"] == phase and row["cycle"] == cycle
            ]
            if len(batch) != len(SERVICES) or {row["service"] for row in batch} != set(
                SERVICES
            ):
                raise ValueError("Each cycle must contain every service exactly once")
            totals.append(sum(row["memory_usage_bytes"] for row in batch))
            swap_totals.append(sum(row["memory_swap_bytes"] for row in batch))
            footprints.append(totals[-1] + swap_totals[-1])
        services = {}
        for service in SERVICES:
            samples = sorted(
                (
                    row
                    for row in rows
                    if row["phase"] == phase and row["service"] == service
                ),
                key=lambda row: row["cycle"],
            )
            cpu = []
            durations = []
            for before, after in zip(samples, samples[1:]):
                delta = after["cpu_total_ns"] - before["cpu_total_ns"]
                elapsed = after["monotonic_ns"] - before["monotonic_ns"]
                if delta < 0 or elapsed <= 0:
                    raise ValueError("Counter reset or non-increasing sample time")
                cpu.append(100 * delta / elapsed)
                durations.append(elapsed)
            if not cpu:
                raise ValueError(
                    "At least two samples per phase and service are required"
                )
            memory = [row["memory_usage_bytes"] for row in samples]
            swap = [row["memory_swap_bytes"] for row in samples]
            footprint = [ram + paged for ram, paged in zip(memory, swap)]
            services[service] = {
                "samples": len(samples),
                "observed_seconds": round(sum(durations) / 1e9, 3),
                "cpu_mean_percent_one_core": round(
                    sum(c * d for c, d in zip(cpu, durations)) / sum(durations), 4
                ),
                "cpu_max_interval_percent_one_core": round(max(cpu), 4),
                "memory_mean_mib": round(statistics.mean(memory) / 2**20, 3),
                "memory_max_mib": round(max(memory) / 2**20, 3),
                "swap_mean_mib": round(statistics.mean(swap) / 2**20, 3),
                "swap_max_mib": round(max(swap) / 2**20, 3),
                "memory_plus_swap_mean_mib": round(
                    statistics.mean(footprint) / 2**20, 3
                ),
                "memory_plus_swap_max_mib": round(max(footprint) / 2**20, 3),
            }
        result[phase] = {
            "services": services,
            "total_cpu_mean_percent_one_core": round(
                sum(value["cpu_mean_percent_one_core"] for value in services.values()),
                4,
            ),
            "total_memory_mean_mib": round(statistics.mean(totals) / 2**20, 3),
            "total_memory_max_sampled_mib": round(max(totals) / 2**20, 3),
            "total_swap_mean_mib": round(statistics.mean(swap_totals) / 2**20, 3),
            "total_swap_max_sampled_mib": round(max(swap_totals) / 2**20, 3),
            "total_memory_plus_swap_mean_mib": round(
                statistics.mean(footprints) / 2**20, 3
            ),
            "total_memory_plus_swap_max_sampled_mib": round(max(footprints) / 2**20, 3),
        }
    return result


def capture(args):
    output = Path(args.output)
    output.mkdir(parents=True, exist_ok=True)
    if any(
        (output / name).exists()
        for name in ("metadata.json", "raw.jsonl", "summary.json", "load.json")
    ):
        raise FileExistsError("Use a fresh results directory")
    engine = Engine()
    project = stand.project_name()
    listing = [
        item
        for item in engine.get("/containers/json")
        if item["Labels"].get("com.docker.compose.project") == project
        and item["Labels"].get("com.docker.compose.service") in SERVICES
    ]
    containers = {
        item["Labels"]["com.docker.compose.service"]: item["Id"] for item in listing
    }
    if len(listing) != len(SERVICES) or set(containers) != set(SERVICES):
        raise RuntimeError(
            "Exactly one running container per release service is required"
        )
    before = {
        service: container_state(engine, identifier)
        for service, identifier in containers.items()
    }
    info = engine.get("/info")
    images = {}
    for service, state in before.items():
        image = engine.get(f"/images/{quote(state['image_id'], safe=':')}/json")
        images[service] = {
            "id": image["Id"],
            "created": image["Created"],
            "architecture": image["Architecture"],
            "os": image["Os"],
            "repo_digests": image.get("RepoDigests", []),
        }
    sources = (
        "backend/Dockerfile",
        "backend/.dockerignore",
        "backend/uv.lock",
        "backend/pyproject.toml",
        "app/pubspec.lock",
        "admin/package-lock.json",
        "infra/compose.yaml",
        "infra/caddy/Caddyfile",
        "infra/caddy/errors.caddy",
        "infra/caddy/download.caddy",
        "infra/release/compose.yaml",
        "infra/release/stand.py",
        "infra/release/demo.py",
        "infra/release/resources.py",
    )
    backend_files = [
        *(stand.ROOT / "backend/src").rglob("*.py"),
        stand.ROOT / "backend/uv.lock",
        stand.ROOT / "backend/pyproject.toml",
    ]
    source_hashes = {
        str(path.relative_to(stand.ROOT)): hashlib.sha256(path.read_bytes()).hexdigest()
        for path in backend_files
    }
    image_hashes = json.loads(
        subprocess.check_output(
            [
                "docker",
                "exec",
                containers["api"],
                "python",
                "-c",
                "import hashlib,json,pathlib; root=pathlib.Path('/app'); "
                "print(json.dumps({'backend/'+str(p.relative_to(root)):"
                "hashlib.sha256(p.read_bytes()).hexdigest() "
                "for p in [*(root/'src').rglob('*.py'), "
                "root/'uv.lock', root/'pyproject.toml']}))",
            ],
            text=True,
        )
    )
    if (
        image_hashes != source_hashes
        or len({before[name]["image_id"] for name in ("api", "worker", "scheduler")})
        != 1
    ):
        raise ValueError("Backend processes must share the current source image")
    sessions = json.loads(Path(args.sessions).read_text())
    metadata = {
        "started_at": datetime.now(timezone.utc).isoformat(),
        "source_commit": subprocess.check_output(
            ["git", "rev-parse", "HEAD"], cwd=stand.ROOT, text=True
        ).strip(),
        "source_sha256": {
            name: hashlib.sha256((stand.ROOT / name).read_bytes()).hexdigest()
            for name in sources
        }
        | source_hashes,
        "backend_image_sources_verified": True,
        "project": project,
        "engine": {
            key: info.get(key)
            for key in (
                "ServerVersion",
                "OperatingSystem",
                "KernelVersion",
                "Architecture",
                "NCPU",
                "MemTotal",
                "CgroupVersion",
                "CgroupDriver",
            )
        },
        "cpu_model": next(
            line.split(":", 1)[1].strip()
            for line in Path("/proc/cpuinfo").read_text().splitlines()
            if line.startswith("model name")
        ),
        "python": platform.python_version(),
        "compose": subprocess.check_output(
            ["docker", "compose", "version", "--short"], text=True
        ).strip(),
        "host_before": host_state(),
        "containers_before": before,
        "images": images,
        "cni_hosts_workaround": (stand.PRIVATE / "compose.cni.json").exists(),
        "warmup_seconds": args.warmup,
        "idle_seconds": args.idle,
        "load_seconds": args.load,
        "interval_seconds": args.interval,
        "origin": args.origin,
        "scope": "Local shared WSL2 host; synthetic API reads, no physical Android, no pilot capacity claim",
        "cpu_method": "100 * delta(cpu_total_ns) / delta(monotonic_ns); 100 percent equals one logical CPU",
        "memory_method": "Local cgroup v2 memory.current including cache, memory.swap.current separately; not RSS; MiB = bytes / 2**20; Engine usage retained for comparison",
    }
    print(f"Warmup: {args.warmup:g}s", flush=True)
    time.sleep(args.warmup)
    rows = []
    with (
        ThreadPoolExecutor(max_workers=len(SERVICES)) as pool,
        (output / "raw.jsonl").open("x") as raw_file,
    ):
        for phase, duration in (("idle", args.idle), ("load", args.load)):
            began = time.monotonic()
            future = None
            for cycle in range(math.ceil(duration / args.interval) + 1):
                deadline = began + min(cycle * args.interval, duration)
                time.sleep(max(0, deadline - time.monotonic()))
                if (
                    future is not None
                    and cycle == math.ceil(duration / args.interval)
                    and not future.done()
                ):
                    raise RuntimeError(
                        "HTTP load exceeded the resource sampling window"
                    )
                batch = list(
                    pool.map(
                        lambda pair: sample(engine, pair[0], pair[1], phase, cycle),
                        before.items(),
                    )
                )
                for row in batch:
                    raw_file.write(json.dumps(row) + "\n")
                raw_file.flush()
                rows.extend(batch)
                if phase == "load" and cycle == 0:
                    future = pool.submit(
                        demo.load, args.origin, args.ca, sessions, args.load, 2, 0.5
                    )
                    began = time.monotonic()
            if future is not None:
                load = future.result()
                demo.write_json(output / "load.json", load)
            print(f"Captured {phase}: {duration:g}s", flush=True)
    after = {
        service: container_state(engine, identifier)
        for service, identifier in containers.items()
    }
    metadata.update(
        {
            "finished_at": datetime.now(timezone.utc).isoformat(),
            "host_after": host_state(),
            "containers_after": after,
        }
    )
    demo.write_json(output / "metadata.json", metadata)
    for service in SERVICES:
        if (
            before[service] != after[service]
            or after[service]["oom_killed"]
            or after[service]["status"] != "running"
        ):
            raise RuntimeError(
                f"Container changed or failed during measurement: {service}"
            )
    summary = summarize(rows)
    latencies = sorted(sample["elapsed_ms"] for sample in load["samples"])
    summary["http"] = {
        "requests": load["requests"],
        "errors": 0,
        "target_requests_per_second": load["target_requests_per_second"],
        "latency_p50_ms": latencies[math.ceil(0.5 * len(latencies)) - 1],
        "latency_p95_ms": latencies[math.ceil(0.95 * len(latencies)) - 1],
        "latency_max_ms": max(latencies),
    }
    demo.write_json(output / "summary.json", summary)
    print(json.dumps(summary, indent=2))


def main():
    parser = argparse.ArgumentParser(
        description="Capture finite release resource measurements"
    )
    parser.add_argument("--output", required=True)
    parser.add_argument("--sessions", required=True)
    parser.add_argument("--origin", default="https://localhost:18411")
    parser.add_argument("--ca", default=str(stand.PRIVATE / "root.crt"))
    parser.add_argument("--warmup", type=float, default=30)
    parser.add_argument("--idle", type=float, default=120)
    parser.add_argument("--load", type=float, default=120)
    parser.add_argument("--interval", type=float, default=5)
    args = parser.parse_args()
    if args.warmup < 0 or min(args.idle, args.load, args.interval) <= 0:
        parser.error("Use positive durations and interval (warmup may be zero)")
    capture(args)


if __name__ == "__main__":
    main()
