#!/usr/bin/env python3
import argparse
import base64
import hashlib
import json
import os
import re
import secrets
import signal
import subprocess
from pathlib import Path
from urllib.parse import urlsplit, urlunsplit

ROOT = Path(__file__).resolve().parents[2]
PRIVATE = ROOT / "infra/release/tmp"
ENV_FILE = PRIVATE / ".env"
BACKEND_SERVICES = ("api", "worker", "scheduler")


def initialize(
    project, http_port, https_port, mailpit_port, release="v0.2.0", load=False
):
    if not re.fullmatch(r"campus-release-[a-z0-9-]+", project):
        raise ValueError("Use a dedicated campus-release-* project")
    ports = (http_port, https_port, mailpit_port)
    if len(set(ports)) != 3 or any(not 1024 <= port <= 65535 for port in ports):
        raise ValueError("Use three different unprivileged ports")
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+|[0-9a-f]{40}", release):
        raise ValueError("Use a release version or full commit SHA")
    if load and not re.fullmatch(r"[0-9a-f]{40}", release):
        raise ValueError("A load stand requires the full source commit SHA")
    PRIVATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    values = {
        "COMPOSE_PROJECT_NAME": project,
        "CAMPUS_BACKEND_IMAGE": f"localhost/{project}:{release}",
        "CAMPUS_RELEASE": release,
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
    if load:
        values.update(
            RELEASE_LOAD_STAND="true",
            CAMPUS_SMTP_HOST="",
            CAMPUS_ACCESS_TOKEN_TTL="PT1H",
            CAMPUS_CENTRIFUGO_CONNECTION_TOKEN_TTL="PT20M",
            CAMPUS_CENTRIFUGO_SUBSCRIPTION_TOKEN_TTL="PT20M",
        )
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


def compose_command(arguments, extra_environment=None):
    lines = ENV_FILE.read_text().splitlines()
    project = project_name()
    environment = dict(os.environ)
    for line in lines:
        key, separator, _ = line.partition("=")
        if separator and not key.startswith("#"):
            environment.pop(key, None)
    if extra_environment:
        environment.update(extra_environment)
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
    if "RELEASE_LOAD_STAND=true" in lines:
        for path in (
            "infra/compose.metrics.yaml",
            "infra/load/compose.smoke.yaml",
            "infra/release/compose.load.yaml",
        ):
            command.extend(["-f", str(ROOT / path)])
    cni = PRIVATE / "compose.cni.json"
    if cni.exists():
        command.extend(["-f", str(cni)])
    return [*command, *arguments], environment


def compose(arguments):
    command, environment = compose_command(arguments)
    return subprocess.call(command, env=environment)


def compose_output(arguments, extra_environment=None):
    command, environment = compose_command(arguments, extra_environment)
    return subprocess.check_output(
        command, env=environment, text=True, stderr=subprocess.PIPE
    )


def backend_source_hashes():
    files = (
        *(ROOT / "backend/src").rglob("*.py"),
        ROOT / "backend/uv.lock",
        ROOT / "backend/pyproject.toml",
    )
    return {
        str(path.relative_to(ROOT)): hashlib.sha256(path.read_bytes()).hexdigest()
        for path in files
    }


def verify_backend_source_image(containers, source_hashes):
    if len({containers[name]["image_id"] for name in BACKEND_SERVICES}) != 1:
        raise ValueError("Backend processes must share the current source image")
    image_hashes = json.loads(
        subprocess.check_output(
            [
                "docker",
                "exec",
                containers["api"]["id"],
                "python",
                "-c",
                (
                    "import hashlib,json,pathlib; root=pathlib.Path('/app'); "
                    "print(json.dumps({'backend/'+str(p.relative_to(root)):"
                    "hashlib.sha256(p.read_bytes()).hexdigest() "
                    "for p in [*(root/'src').rglob('*.py'), "
                    "root/'uv.lock', root/'pyproject.toml']}))"
                ),
            ],
            text=True,
        )
    )
    if image_hashes != source_hashes:
        raise ValueError("Backend processes must share the current source image")


def running_backend():
    states = {}
    fields = (
        '{"image_id":{{json .Image}},'
        '"started_at":{{json .State.StartedAt}},"running":{{json .State.Running}}}'
    )
    for service in BACKEND_SERVICES:
        identifiers = compose_output(
            ["ps", "--status", "running", "--quiet", service]
        ).splitlines()
        if len(identifiers) != 1:
            raise ValueError(f"Expected exactly one running {service} container")
        state = json.loads(
            subprocess.check_output(
                [
                    "docker",
                    "inspect",
                    "--type",
                    "container",
                    "--format",
                    fields,
                    identifiers[0],
                ],
                text=True,
            )
        )
        if not state["running"]:
            raise ValueError(f"Expected exactly one running {service} container")
        states[service] = state | {"id": identifiers[0]}
    return states


def migration_counts(postgres, user, database):
    output = compose_output(
        [
            *postgres,
            "psql",
            "-XAt",
            "-v",
            "ON_ERROR_STOP=1",
            "-U",
            user,
            "-d",
            database,
            "-c",
            "SELECT (SELECT count(*) FROM identity_user), "
            "(SELECT count(*) FROM listing)",
        ]
    )
    counts = tuple(int(value) for value in output.strip().split("|"))
    if len(counts) != 2 or min(counts) <= 0:
        raise ValueError("Expected synthetic users and listings")
    return counts


def migration_tables(postgres, user, database):
    output = compose_output(
        [
            *postgres,
            "psql",
            "-XAt",
            "-v",
            "ON_ERROR_STOP=1",
            "-U",
            user,
            "-d",
            database,
            "-c",
            "SELECT to_regclass('public.identity_user') IS NOT NULL, "
            "to_regclass('public.listing') IS NOT NULL",
        ]
    )
    return output.strip().split("|")


def migration_revisions(output):
    return set(re.findall(r"^(\w+)(?: \([^)]+\))*\s*$", output, flags=re.MULTILINE))


def _terminate(signum, _frame):
    raise SystemExit(128 + signum)


def migrate_check():
    if not ENV_FILE.is_file():
        print("Migration check failed: run stand.py init first")
        return 1
    database = f"campus_migration_check_{secrets.token_hex(6)}"
    dump = f"/tmp/{database}.dump"
    postgres = ["exec", "-T", "postgres"]
    created = dumped = failed = False
    stage = "configuration"
    user = None
    try:
        previous_term = signal.signal(signal.SIGTERM, _terminate)
    except ValueError:
        previous_term = None
    try:
        config = json.loads(compose_output(["config", "--format", "json"]))
        environment = config["services"]["postgres"]["environment"]
        user = environment["POSTGRES_USER"]
        source = environment["POSTGRES_DB"]
        url = urlsplit(
            config["services"]["migrate"]["environment"]["CAMPUS_DATABASE_URL"]
        )
        copy_url = urlunsplit(url._replace(path=f"/{database}"))
        migrate = [
            "run",
            "--rm",
            "--no-deps",
            "-T",
            "-e",
            "CAMPUS_DATABASE_URL",
            "-e",
            "CAMPUS_LOG_DIRECTORY=/tmp/migration-check-logs",
            "migrate",
            "alembic",
        ]
        migration_environment = {"CAMPUS_DATABASE_URL": copy_url}
        stage = "dump"
        dumped = True
        compose_output(
            [
                *postgres,
                "sh",
                "-c",
                'umask 077; exec pg_dump -Fc -U "$1" -d "$2" -f "$3"',
                "sh",
                user,
                source,
                dump,
            ]
        )
        stage = "create copy"
        created = True
        compose_output(
            [
                *postgres,
                "createdb",
                "-U",
                user,
                "--template=template0",
                database,
            ]
        )
        stage = "restore"
        compose_output(
            [
                *postgres,
                "pg_restore",
                "--exit-on-error",
                "-U",
                user,
                "-d",
                database,
                dump,
            ]
        )
        stage = "restored row counts"
        counts = migration_counts(postgres, user, database)
        stage = "migration head"
        heads = migration_revisions(
            compose_output([*migrate, "heads"], migration_environment)
        )
        if len(heads) != 1:
            raise ValueError("Expected exactly one migration head")
        stage = "upgrade head"
        compose_output([*migrate, "upgrade", "head"], migration_environment)
        if (
            migration_revisions(
                compose_output([*migrate, "current"], migration_environment)
            )
            != heads
        ):
            raise ValueError("Current revision differs from head")
        if migration_counts(postgres, user, database) != counts:
            raise ValueError("Row counts changed before rollback")
        stage = "downgrade base"
        compose_output([*migrate, "downgrade", "base"], migration_environment)
        if migration_revisions(
            compose_output([*migrate, "current"], migration_environment)
        ):
            raise ValueError("Current revision is not base")
        if migration_tables(postgres, user, database) != ["f", "f"]:
            raise ValueError("Key tables remain after rollback")
        stage = "upgrade head after rollback"
        compose_output([*migrate, "upgrade", "head"], migration_environment)
        if (
            migration_revisions(
                compose_output([*migrate, "current"], migration_environment)
            )
            != heads
        ):
            raise ValueError("Current revision differs from head")
        if migration_tables(postgres, user, database) != ["t", "t"]:
            raise ValueError("Key tables missing after upgrade")
    except (OSError, subprocess.SubprocessError, ValueError, KeyError):
        failed = True
        print(f"Migration check failed at {stage}; command output withheld")
    finally:
        if previous_term is not None:
            signal.signal(signal.SIGTERM, previous_term)
        cleanup = []
        if created:
            cleanup.append(
                [
                    *postgres,
                    "dropdb",
                    "-U",
                    user,
                    "--if-exists",
                    "--force",
                    database,
                ]
            )
        if dumped:
            cleanup.append([*postgres, "rm", "-f", dump])
        for command in cleanup:
            try:
                compose_output(command)
            except (OSError, subprocess.SubprocessError, ValueError):
                failed = True
                print("Migration check failed at cleanup; command output withheld")
    if not failed:
        print(
            "Migration check passed: dump -> restore -> upgrade head -> downgrade base "
            f"-> upgrade head; head={next(iter(heads))}; "
            f"initial users={counts[0]}, listings={counts[1]}; "
            "rollback recreates an empty schema; copy removed"
        )
    return int(failed)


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
    parser = argparse.ArgumentParser(description="Manage an isolated release stand")
    actions = parser.add_subparsers(dest="action", required=True)
    init = actions.add_parser("init")
    init.add_argument("--project", default="campus-release-110-local")
    init.add_argument("--http-port", type=int, default=18510)
    init.add_argument("--https-port", type=int, default=18511)
    init.add_argument("--mailpit-port", type=int, default=18512)
    init.add_argument("--release", default="v0.2.0")
    init.add_argument("--load", action="store_true")
    command = actions.add_parser("compose")
    command.add_argument("arguments", nargs=argparse.REMAINDER)
    actions.add_parser("seed")
    actions.add_parser("cni-hosts")
    actions.add_parser("migrate-check")
    args = parser.parse_args()
    if args.action == "init":
        initialize(
            args.project,
            args.http_port,
            args.https_port,
            args.mailpit_port,
            args.release,
            args.load,
        )
        return 0
    if args.action == "seed":
        return compose(["exec", "-T", "api", "campus-seed"])
    if args.action == "migrate-check":
        return migrate_check()
    if args.action == "cni-hosts":
        cni_hosts()
        return 0
    return compose(args.arguments)


if __name__ == "__main__":
    raise SystemExit(main())
