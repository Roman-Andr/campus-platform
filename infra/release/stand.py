#!/usr/bin/env python3
import argparse
import base64
import json
import os
from pathlib import Path
import re
import secrets
import subprocess

ROOT = Path(__file__).resolve().parents[2]
PRIVATE = ROOT / "infra/release/tmp"
ENV_FILE = PRIVATE / ".env"


def initialize(project, http_port, https_port, mailpit_port):
    if not re.fullmatch(r"campus-release-[a-z0-9-]+", project):
        raise ValueError("Use a dedicated campus-release-* project")
    ports = (http_port, https_port, mailpit_port)
    if len(set(ports)) != 3 or any(not 1024 <= port <= 65535 for port in ports):
        raise ValueError("Use three different unprivileged ports")
    PRIVATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    values = {
        "COMPOSE_PROJECT_NAME": project,
        "CAMPUS_BACKEND_IMAGE": f"localhost/{project}:v0.1.0",
        "CAMPUS_RELEASE": "v0.1.0",
        "CAMPUS_ENVIRONMENT": "staging",
        "POSTGRES_DB": "campus_test_release",
        "POSTGRES_PASSWORD": secrets.token_hex(24),
        "REDIS_PASSWORD": secrets.token_hex(24),
        "RUSTFS_ACCESS_KEY": secrets.token_hex(16),
        "RUSTFS_SECRET_KEY": secrets.token_hex(32),
        "CENTRIFUGO_TOKEN_HMAC_SECRET": secrets.token_hex(32),
        "CENTRIFUGO_HTTP_API_KEY": secrets.token_hex(32),
        "CAMPUS_AUTH_SECRET_KEY": secrets.token_hex(32),
        "CAMPUS_REGISTRATION_GUARD_SECRET": secrets.token_hex(32),
        "CAMPUS_CURSOR_SECRET_KEY": secrets.token_hex(32),
        "CAMPUS_IDEMPOTENCY_ENCRYPTION_KEYS": base64.b64encode(
            secrets.token_bytes(32)
        ).decode(),
        "CAMPUS_SECOND_FACTOR_ENCRYPTION_KEYS": base64.b64encode(
            secrets.token_bytes(32)
        ).decode(),
        "CADDY_HTTP_PORT": f"127.0.0.1:{http_port}",
        "CADDY_HTTPS_PORT": f"127.0.0.1:{https_port}",
        "RELEASE_MAILPIT_PORT": str(mailpit_port),
        "CAMPUS_WEB_ORIGIN": f"https://localhost:{https_port}",
        "CAMPUS_REALTIME_ORIGIN": f"wss://localhost:{https_port}",
        "CAMPUS_S3_ENDPOINT_URL": "http://rustfs:9000",
        "CAMPUS_STORAGE_ALLOWED_ORIGINS": f"https://localhost:{https_port}",
        "CAMPUS_WEB_ROOT": str(PRIVATE / "web"),
        "CAMPUS_DOWNLOAD_ROOT": str(PRIVATE / "download"),
    }
    source = (ROOT / "infra/.env.example").read_text().splitlines()
    configured = []
    for line in source:
        key = line.partition("=")[0]
        configured.append(f"{key}={values.pop(key)}" if key in values else line)
    configured.extend(f"{key}={value}" for key, value in values.items())
    descriptor = os.open(ENV_FILE, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(descriptor, "w") as output:
        output.write("\n".join(configured) + "\n")
    for directory in ("web/student", "web/admin", "download"):
        (PRIVATE / directory).mkdir(parents=True, exist_ok=True)
    print(f"Created {ENV_FILE}; existing configuration is never overwritten")


def project_name():
    project = next(
        line.split("=", 1)[1]
        for line in ENV_FILE.read_text().splitlines()
        if line.startswith("COMPOSE_PROJECT_NAME=")
    )
    if not re.fullmatch(r"campus-release-[a-z0-9-]+", project):
        raise ValueError("Refusing a non-release Compose project")
    return project


def compose(arguments):
    lines = ENV_FILE.read_text().splitlines()
    project = project_name()
    environment = dict(os.environ)
    for line in lines:
        key, separator, _ = line.partition("=")
        if separator and not key.startswith("#"):
            environment.pop(key, None)
    command = [
        "docker",
        "compose",
        "--project-name",
        project,
        "--env-file",
        str(ENV_FILE),
        "-f",
        str(ROOT / "infra/compose.yaml"),
        "-f",
        str(ROOT / "infra/release/compose.yaml"),
    ]
    cni = PRIVATE / "compose.cni.json"
    if cni.exists():
        command.extend(["-f", str(cni)])
    return subprocess.call([*command, *arguments], env=environment)


def cni_hosts():
    project = project_name()
    hosts = {}
    for service, network in (
        ("postgres", "data"),
        ("redis", "data"),
        ("mailpit", "data"),
        ("centrifugo", "edge"),
        ("rustfs", "edge"),
    ):
        info = json.loads(
            subprocess.check_output(
                ["docker", "inspect", f"{project}-{service}-1"], text=True
            )
        )[0]
        hosts[service] = info["NetworkSettings"]["Networks"][f"{project}_{network}"][
            "IPAddress"
        ]
    # Legacy CNI returns NXDOMAIN instead of consulting the second network DNS.
    (PRIVATE / "compose.cni.json").write_text(
        json.dumps(
            {
                "services": {
                    service: {"extra_hosts": hosts}
                    for service in ("api", "worker", "scheduler", "migrate")
                }
            },
            indent=2,
        )
        + "\n"
    )
    print("Created private CNI host mappings; recreate only api, worker and scheduler")


def main():
    parser = argparse.ArgumentParser(
        description="Manage only the isolated v0.1.0 stand"
    )
    actions = parser.add_subparsers(dest="action", required=True)
    init = actions.add_parser("init")
    init.add_argument("--project", default="campus-release-41")
    init.add_argument("--http-port", type=int, default=18410)
    init.add_argument("--https-port", type=int, default=18411)
    init.add_argument("--mailpit-port", type=int, default=18412)
    command = actions.add_parser("compose")
    command.add_argument("arguments", nargs=argparse.REMAINDER)
    actions.add_parser("seed")
    actions.add_parser("cni-hosts")
    args = parser.parse_args()
    if args.action == "init":
        initialize(args.project, args.http_port, args.https_port, args.mailpit_port)
        return 0
    if args.action == "seed":
        return compose(["exec", "-T", "api", "campus-seed"])
    if args.action == "cni-hosts":
        cni_hosts()
        return 0
    return compose(args.arguments)


if __name__ == "__main__":
    raise SystemExit(main())
