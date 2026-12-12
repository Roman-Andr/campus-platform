#!/usr/bin/env python3
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import time

import stand


def run(output):
    project = stand.project_name()
    if not project.startswith("campus-release-110-"):
        raise ValueError("Use a new campus-release-110-* project")
    lines = stand.ENV_FILE.read_text().splitlines()
    if "RELEASE_LOAD_STAND=true" not in lines:
        raise ValueError("Initialize with --load and the clean source commit SHA")
    source = stand.ROOT
    commit = subprocess.check_output(
        ["git", "rev-parse", "HEAD"], cwd=source, text=True
    ).strip()
    if f"CAMPUS_RELEASE={commit}" not in lines:
        raise ValueError("The stand release must match HEAD")
    if subprocess.check_output(
        ["git", "status", "--porcelain"], cwd=source, text=True
    ).strip():
        raise ValueError("Commit the release tooling before measuring it")
    backend = stand.running_backend()
    source_hashes = stand.backend_source_hashes()
    stand.verify_backend_source_image(backend, source_hashes)
    output.mkdir()
    private = stand.PRIVATE / ("load-" + output.name)
    private.mkdir(mode=0o700)
    tokens = private / "tokens.json"
    dc = [sys.executable, str(source / "infra/release/stand.py"), "compose"]
    uv = ["uv", "run", "--project", str(source / "infra/load"), "--locked", "python"]
    mounts = [
        "run",
        "--no-deps",
        "--rm",
        "-T",
        "--user",
        "0:0",
        "-v",
        f"{source / 'infra/load'}:/trial:ro",
        "-v",
        f"{output}:/evidence",
        "-v",
        f"{private}:/private",
        "migrate",
        "python",
        "/trial/fixtures.py",
        "--dedicated-database",
    ]
    codes = {}
    with (output / "seed.json").open("x") as seed:
        subprocess.run(
            [
                *dc,
                "run",
                "--no-deps",
                "--rm",
                "-T",
                "migrate",
                "campus-sample",
                "--dedicated-database",
                "generate",
            ],
            check=True,
            stdout=seed,
        )
    environment = dict(os.environ)
    environment.update(
        LOAD_API_URL="http://127.0.0.1:18000",
        LOAD_WEBSOCKET_URL="ws://127.0.0.1:18001/connection/websocket",
        LOAD_API_METRICS_URLS="http://127.0.0.1:19001/metrics",
        LOAD_PROMETHEUS_URL="http://127.0.0.1:9090",
    )
    compose_args = [
        "--project-name",
        project,
        "--env-file",
        str(stand.ENV_FILE),
        "-f",
        str(source / "infra/compose.yaml"),
        "-f",
        str(source / "infra/release/compose.yaml"),
        "-f",
        str(source / "infra/compose.metrics.yaml"),
        "-f",
        str(source / "infra/load/compose.smoke.yaml"),
        "-f",
        str(source / "infra/release/compose.load.yaml"),
    ]
    cni = stand.PRIVATE / "compose.cni.json"
    if cni.exists():
        compose_args += ["-f", str(cni)]
    for line in lines:
        key, separator, _ = line.partition("=")
        if separator and not key.startswith("#"):
            environment.pop(key, None)
    sampler = subprocess.Popen(
        ["bash", str(source / "infra/load/resources.sh"), str(output), *compose_args],
        env=environment,
    )
    try:
        codes["prepare"] = subprocess.call(
            [
                *dc,
                *mounts,
                "prepare",
                "--config",
                "/trial/trial.toml",
                "--commit",
                commit,
                "--output",
                "/evidence/prepared.json",
                "--tokens",
                "/private/tokens.json",
            ]
        )
        if codes["prepare"] == 0:
            codes["generator"] = subprocess.call(
                [
                    *uv,
                    str(source / "infra/load/run.py"),
                    "--dedicated-stand",
                    "--smoke",
                    "--manifest",
                    str(output / "prepared.json"),
                    "--tokens",
                    str(tokens),
                    "--output",
                    str(output),
                ],
                env=environment,
            )
            codes["database"] = subprocess.call(
                [
                    *dc,
                    *mounts,
                    "verify",
                    "--manifest",
                    "/evidence/prepared.json",
                    "--burst",
                    "/evidence/burst.json",
                    "--output",
                    "/evidence/database.json",
                ]
            )
    finally:
        if sampler.poll() is None:
            sampler.terminate()
            sampler.wait(timeout=30)
            codes["resource_sampler"] = (
                0 if sampler.returncode == -15 else sampler.returncode
            )
        else:
            codes["resource_sampler"] = sampler.returncode or 1
        tokens.unlink(missing_ok=True)
    if stand.running_backend() != backend:
        raise ValueError("A backend container changed during the local rehearsal")
    stand.verify_backend_source_image(backend, source_hashes)
    with (output / "backend-source.json").open("x") as destination:
        json.dump(
            {"commit": commit, "containers": backend, "source_sha256": source_hashes},
            destination,
            indent=2,
            sort_keys=True,
        )
        destination.write("\n")
    codes["report"] = subprocess.call(
        [
            *uv,
            str(source / "infra/load/report.py"),
            "--smoke",
            str(output),
        ],
        env=environment,
    )
    with (output / "exit-codes.json").open("x") as destination:
        json.dump(
            {
                "commit": commit,
                "project": project,
                "mode": "local-not-acceptance",
                "finished_unix": time.time(),
                "exit_codes": codes,
            },
            destination,
            indent=2,
        )
        destination.write("\n")
    return int(any(codes.values()))


def main():
    parser = argparse.ArgumentParser(
        description="Run trial.toml locally, never release acceptance"
    )
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    return run(args.output.resolve())


if __name__ == "__main__":
    raise SystemExit(main())
