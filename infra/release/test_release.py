import io
import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import demo
import load_local
import resources
import stand


class StandTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.private = Path(temporary.name) / "private"
        self.environment = self.private / ".env"
        self.migration_at_base = False
        for name, value in (("PRIVATE", self.private), ("ENV_FILE", self.environment)):
            replacement = patch.object(stand, name, value)
            replacement.start()
            self.addCleanup(replacement.stop)

    def initialize(self):
        stand.initialize("campus-release-test", 18410, 18411, 18412)

    def test_private_configuration_and_no_overwrite(self):
        self.initialize()
        original = self.environment.read_bytes()
        values = dict(
            line.split("=", 1)
            for line in original.decode().splitlines()
            if line and not line.startswith("#")
        )
        self.assertEqual(self.environment.stat().st_mode & 0o777, 0o600)
        self.assertEqual(self.private.stat().st_mode & 0o777, 0o700)
        self.assertEqual(values["CADDY_HTTPS_PORT"], "127.0.0.1:18411")
        self.assertEqual(values["COMPOSE_PROJECT_NAME"], "campus-release-test")
        self.assertEqual(values["CAMPUS_RELEASE"], "v0.2.0")
        self.assertEqual(
            values["CAMPUS_BACKEND_IMAGE"], "localhost/campus-release-test:v0.2.0"
        )
        self.assertNotEqual(values["POSTGRES_PASSWORD"], values["REDIS_PASSWORD"])
        self.assertTrue((self.private / "web/student").is_dir())
        with self.assertRaises(FileExistsError):
            self.initialize()
        self.assertEqual(self.environment.read_bytes(), original)

    def test_reject_shared_projects_and_invalid_ports(self):
        for project in ("campus", "campus-stage", "../campus-release-test"):
            with self.subTest(project=project), self.assertRaises(ValueError):
                stand.initialize(project, 18410, 18411, 18412)
        for ports in ((18410, 18410, 18412), (80, 18411, 18412), (18410, 18411, 65536)):
            with self.subTest(ports=ports), self.assertRaises(ValueError):
                stand.initialize("campus-release-test", *ports)

    def test_load_configuration_requires_commit_and_has_long_lived_local_tokens(self):
        with self.assertRaisesRegex(ValueError, "full source commit"):
            stand.initialize("campus-release-test", 18410, 18411, 18412, load=True)
        stand.initialize(
            "campus-release-test", 18410, 18411, 18412, "a" * 40, load=True
        )
        values = self.environment.read_text().splitlines()
        self.assertIn("CAMPUS_ACCESS_TOKEN_TTL=PT1H", values)
        self.assertIn("CAMPUS_CENTRIFUGO_CONNECTION_TOKEN_TTL=PT20M", values)
        self.assertIn("CAMPUS_CENTRIFUGO_SUBSCRIPTION_TOKEN_TTL=PT20M", values)
        self.assertIn("CAMPUS_SMTP_HOST=", values)
        self.assertIn("RELEASE_LOAD_STAND=true", values)
        with patch.object(stand.subprocess, "call", return_value=0) as call:
            stand.compose(["config", "--quiet"])
        self.assertIn(
            str(stand.ROOT / "infra/compose.metrics.yaml"), call.call_args.args[0]
        )
        self.assertIn(
            str(stand.ROOT / "infra/release/compose.load.yaml"), call.call_args.args[0]
        )

    def test_running_backend_uses_scoped_compose_service_ids(self):
        states = {
            name: {
                "id": f"{name}-id",
                "image_id": "shared-image",
                "started_at": "2026-12-12T10:00:00Z",
                "running": True,
            }
            for name in stand.BACKEND_SERVICES
        }
        with (
            patch.object(
                stand,
                "compose_output",
                side_effect=[f"{state['id']}\n" for state in states.values()],
            ) as compose,
            patch.object(
                stand.subprocess,
                "check_output",
                side_effect=[
                    json.dumps(
                        {key: value for key, value in state.items() if key != "id"}
                    )
                    for state in states.values()
                ],
            ) as inspect,
        ):
            self.assertEqual(stand.running_backend(), states)
        self.assertEqual(
            [call.args[0] for call in compose.call_args_list],
            [
                ["ps", "--status", "running", "--quiet", name]
                for name in stand.BACKEND_SERVICES
            ],
        )
        self.assertEqual(
            [call.args[0][-1] for call in inspect.call_args_list],
            [state["id"] for state in states.values()],
        )
        for identifiers in ("", "api-first\napi-second\n"):
            with (
                self.subTest(identifiers=identifiers),
                patch.object(stand, "compose_output", return_value=identifiers),
                patch.object(stand.subprocess, "check_output") as inspect,
            ):
                with self.assertRaisesRegex(ValueError, "one running api"):
                    stand.running_backend()
                inspect.assert_not_called()

    def test_local_load_rejects_stale_and_mixed_images_before_seeding(self):
        sha = "a" * 40
        stand.initialize("campus-release-110-test", 18410, 18411, 18412, sha, load=True)
        source = {"backend/src/current.py": "current"}
        for worker_image, actual in (("stale", source), ("shared", {})):
            states = {
                name: {
                    "id": name,
                    "image_id": worker_image if name == "worker" else "shared",
                }
                for name in stand.BACKEND_SERVICES
            }
            output = self.private / "evidence"
            with (
                self.subTest(worker_image=worker_image),
                patch.object(stand, "running_backend", return_value=states),
                patch.object(stand, "backend_source_hashes", return_value=source),
                patch.object(
                    stand.subprocess,
                    "check_output",
                    side_effect=[sha, "", json.dumps(actual)],
                ),
                patch.object(stand.subprocess, "run") as seed,
                patch.object(stand.subprocess, "Popen") as sampler,
                patch.object(stand.subprocess, "call") as generator,
                self.assertRaisesRegex(ValueError, "current source image"),
            ):
                load_local.run(output)
            self.assertFalse(output.exists())
            seed.assert_not_called()
            sampler.assert_not_called()
            generator.assert_not_called()

    def test_local_load_saves_evidence_only_for_unchanged_backend(self):
        sha = "a" * 40
        stand.initialize("campus-release-110-test", 18410, 18411, 18412, sha, load=True)
        source = {"backend/src/current.py": "current"}
        before = {
            name: {"id": name, "image_id": "shared", "started_at": "initial"}
            for name in stand.BACKEND_SERVICES
        }
        for restarted in (False, True):
            after = (
                before | {"worker": before["worker"] | {"started_at": "now"}}
                if restarted
                else before
            )
            output = self.private / f"evidence-{restarted}"
            with (
                self.subTest(restarted=restarted),
                patch.object(stand, "running_backend", side_effect=[before, after]),
                patch.object(stand, "backend_source_hashes", return_value=source),
                patch.object(
                    stand.subprocess,
                    "check_output",
                    side_effect=[sha, "", json.dumps(source), json.dumps(source)],
                ),
                patch.object(stand.subprocess, "run"),
                patch.object(stand.subprocess, "Popen") as sampler,
                patch.object(stand.subprocess, "call", return_value=0) as call,
            ):
                sampler.return_value.poll.return_value = None
                sampler.return_value.returncode = -15
                if restarted:
                    with self.assertRaisesRegex(ValueError, "container changed"):
                        load_local.run(output)
                else:
                    self.assertEqual(load_local.run(output), 0)
            evidence = output / "backend-source.json"
            if restarted:
                self.assertFalse(evidence.exists())
                self.assertEqual(call.call_count, 3)
            else:
                self.assertEqual(
                    json.loads(evidence.read_text()),
                    {"commit": sha, "containers": before, "source_sha256": source},
                )
                self.assertEqual(call.call_count, 4)

    def test_release_rejects_invalid_image_tags(self):
        for release in ("latest", "../tag", "a" * 39, "v0.2.0;false"):
            with self.subTest(release=release), self.assertRaises(ValueError):
                stand.initialize("campus-release-test", 18410, 18411, 18412, release)
        self.assertFalse(self.environment.exists())

    def test_compose_has_explicit_project_and_no_inherited_secret(self):
        self.initialize()
        with (
            patch.dict(os.environ, {"POSTGRES_PASSWORD": "foreign-secret"}),
            patch.object(stand.subprocess, "call", return_value=0) as call,
        ):
            self.assertEqual(stand.compose(["config", "--quiet"]), 0)
        command = call.call_args.args[0]
        self.assertEqual(
            command[:4], ["docker", "compose", "--project-name", "campus-release-test"]
        )
        self.assertIn(str(self.environment), command)
        self.assertNotIn("POSTGRES_PASSWORD", call.call_args.kwargs["env"])
        self.environment.write_text("COMPOSE_PROJECT_NAME=campus-stage\n")
        with self.assertRaises(ValueError):
            stand.compose(["down"])
        with self.assertRaises(ValueError):
            stand.cni_hosts()

    def migration_output(self, arguments):
        if arguments[-2:] == ["downgrade", "base"]:
            self.migration_at_base = True
        if arguments[-2:] == ["upgrade", "head"]:
            self.migration_at_base = False
        if arguments[0] == "config":
            return json.dumps(
                {
                    "services": {
                        "postgres": {
                            "environment": {
                                "POSTGRES_USER": "campus",
                                "POSTGRES_DB": "campus_test_release",
                            }
                        },
                        "migrate": {
                            "environment": {
                                "CAMPUS_DATABASE_URL": "postgresql+asyncpg://campus:private@postgres:5432/campus_test_release"
                            }
                        },
                    }
                }
            )
        if "psql" in arguments:
            if "to_regclass" in arguments[-1]:
                return "f|f\n" if self.migration_at_base else "t|t\n"
            return "2|1\n"
        if arguments[-1] == "heads":
            return "abc123 (head)\n"
        if arguments[-1] == "current":
            return "" if self.migration_at_base else "abc123 (head)\n"
        return ""

    def test_migrate_check_full_rollback_recreates_schema_and_cleans_up(self):
        self.initialize()
        calls = []
        environments = []

        def output(arguments, extra_environment=None):
            calls.append(arguments)
            environments.append(extra_environment)
            return self.migration_output(arguments)

        with (
            patch.object(stand, "compose_output", side_effect=output),
            patch.object(stand, "compose") as compose,
            patch("sys.stdout", new_callable=io.StringIO) as log,
        ):
            self.assertEqual(stand.migrate_check(), 0)
        compose.assert_not_called()
        self.assertIn("initial users=2, listings=1", log.getvalue())
        self.assertIn("rollback recreates an empty schema", log.getvalue())
        self.assertIn("copy removed", log.getvalue())
        count_queries = [c for c in calls if "psql" in c and "count(*)" in c[-1]]
        self.assertEqual(len(count_queries), 2)
        self.assertEqual(sum("psql" in c and "to_regclass" in c[-1] for c in calls), 2)
        self.assertNotIn("private", log.getvalue())
        migrations = [c[-2:] for c in calls if c[0] == "run" and c[-2] != "alembic"]
        self.assertEqual(
            migrations,
            [["upgrade", "head"], ["downgrade", "base"], ["upgrade", "head"]],
        )
        created = next(c for c in calls if "createdb" in c)[-1]
        self.assertTrue(created.startswith("campus_migration_check_"))
        self.assertNotEqual(created, "campus_test_release")
        self.assertEqual(
            calls[-2],
            [
                "exec",
                "-T",
                "postgres",
                "dropdb",
                "-U",
                "campus",
                "--if-exists",
                "--force",
                created,
            ],
        )
        self.assertEqual(
            calls[-1], ["exec", "-T", "postgres", "rm", "-f", f"/tmp/{created}.dump"]
        )
        for command in calls:
            if command[0] == "run":
                self.assertIn("CAMPUS_DATABASE_URL", command)
                self.assertIn("--no-deps", command)
                self.assertNotIn("postgres://campus:private", " ".join(command))
        urls = [
            environment["CAMPUS_DATABASE_URL"]
            for environment in environments
            if environment and "CAMPUS_DATABASE_URL" in environment
        ]
        self.assertEqual(
            urls,
            [f"postgresql+asyncpg://campus:private@postgres:5432/{created}"] * 7,
        )

    def test_migrate_check_failure_returns_nonzero_and_cleans_up(self):
        self.initialize()
        calls = []

        def output(arguments, extra_environment=None):
            calls.append(arguments)
            if "pg_restore" in arguments:
                raise subprocess.CalledProcessError(1, arguments)
            return self.migration_output(arguments)

        with (
            patch.object(stand, "compose_output", side_effect=output),
            patch("sys.stdout", new_callable=io.StringIO) as log,
        ):
            self.assertNotEqual(stand.migrate_check(), 0)
        self.assertIn("failed at restore", log.getvalue())
        self.assertNotIn("private", log.getvalue())
        self.assertTrue(any("dropdb" in command for command in calls))

    def test_migrate_check_removes_partially_created_copy(self):
        self.initialize()
        calls = []

        def output(arguments, extra_environment=None):
            calls.append(arguments)
            if "createdb" in arguments:
                raise subprocess.CalledProcessError(1, arguments)
            return self.migration_output(arguments)

        with (
            patch.object(stand, "compose_output", side_effect=output),
            patch("sys.stdout", new_callable=io.StringIO) as log,
        ):
            self.assertNotEqual(stand.migrate_check(), 0)
        self.assertIn("failed at create copy", log.getvalue())
        self.assertTrue(any("dropdb" in command for command in calls))
        self.assertTrue(any("rm" in command for command in calls))

    def test_migrate_check_rejects_broken_cycle_invariants(self):
        self.initialize()
        cases = (
            "rows",
            "heads",
            "base revision",
            "base tables",
            "new head",
            "new tables",
        )
        for failure in cases:
            with self.subTest(failure=failure):
                self.migration_at_base = False
                upgrades = 0
                calls = []

                def output(arguments, extra_environment=None):
                    nonlocal upgrades
                    calls.append(arguments)
                    if arguments[-2:] == ["downgrade", "base"]:
                        self.migration_at_base = True
                    if arguments[-2:] == ["upgrade", "head"]:
                        upgrades += 1
                        self.migration_at_base = False
                    result = self.migration_output(arguments)
                    if "psql" in arguments:
                        if "to_regclass" in arguments[-1]:
                            if failure == "base tables" and self.migration_at_base:
                                return "t|t\n"
                            if failure == "new tables" and upgrades >= 2:
                                return "f|f\n"
                        elif failure == "rows" and upgrades == 0:
                            return "0|0\n"
                    if arguments[-1] == "heads" and failure == "heads":
                        return "abc123 (head)\ndef456 (head)\n"
                    if arguments[-1] == "current":
                        if failure == "base revision" and self.migration_at_base:
                            return "abc123 (head)\n"
                        if failure == "new head" and upgrades >= 2:
                            return "def456 (head)\n"
                    return result

                with (
                    patch.object(stand, "compose_output", side_effect=output),
                    patch("sys.stdout", new_callable=io.StringIO) as log,
                ):
                    self.assertNotEqual(stand.migrate_check(), 0)
                self.assertNotIn("passed", log.getvalue())
                self.assertTrue(any("dropdb" in command for command in calls))
                self.assertEqual(calls[-1][3:5], ["rm", "-f"])

    def test_migrate_check_requires_initialized_stand(self):
        with (
            patch.object(stand, "compose_output") as output,
            patch("sys.stdout", new_callable=io.StringIO) as log,
            patch("sys.argv", ["stand.py", "migrate-check"]),
        ):
            self.assertNotEqual(stand.main(), 0)
        output.assert_not_called()
        self.assertIn("init first", log.getvalue())


class DemoTest(unittest.TestCase):
    def test_sessions_are_private_and_never_overwritten(self):
        with tempfile.TemporaryDirectory() as directory:
            destination = Path(directory) / "sessions.json"
            demo.write_json(destination, {"access_token": "test-only"}, private=True)
            self.assertEqual(destination.stat().st_mode & 0o777, 0o600)
            with self.assertRaises(FileExistsError):
                demo.write_json(destination, {}, private=True)

    def test_load_reads_only_valid_routes_and_hides_credentials(self):
        requests = []

        class Client:
            def __init__(self, origin, ca, token):
                self.token = token

            def request(self, method, path):
                requests.append((method, path, self.token))

            def close(self):
                pass

        sessions = {
            "listing_id": "test-listing",
            "actors": [
                {"access_token": "owner-secret"},
                {"access_token": "guest-secret"},
            ],
        }
        with patch.object(demo, "Client", Client):
            result = demo.load("https://localhost", None, sessions, 0.03, 2, 0.01)
        self.assertEqual(result["requests"], 6)
        self.assertEqual({method for method, _, _ in requests}, {"GET"})
        self.assertEqual(
            {path for _, path, _ in requests},
            {
                "/api/v1/listings?area=city&kind=giveaway",
                "/api/v1/listings/test-listing",
                "/api/v1/me",
            },
        )
        self.assertEqual(
            {token for _, _, token in requests}, {"owner-secret", "guest-secret"}
        )
        self.assertNotIn("secret", json.dumps(result))

    def test_short_load_still_sends_one_request_per_reader(self):
        with patch.object(demo, "Client") as client:
            result = demo.load(
                "https://localhost",
                None,
                {
                    "listing_id": "test-listing",
                    "actors": [{"access_token": "owner"}, {"access_token": "guest"}],
                },
                0.001,
                2,
                0.5,
            )
        self.assertEqual(result["requests"], 2)
        self.assertEqual({sample["reader"] for sample in result["samples"]}, {0, 1})
        self.assertEqual(client.return_value.request.call_count, 2)

    def test_slow_load_stops_scheduling_at_deadline(self):
        clock = SimpleNamespace(now=0.0)

        def sleep(duration):
            clock.now += duration

        class Client:
            def __init__(self, *args):
                pass

            def request(self, method, path):
                clock.now += 0.03

            def close(self):
                pass

        with (
            patch.object(demo, "Client", Client),
            patch.object(
                demo,
                "time",
                SimpleNamespace(monotonic=lambda: clock.now, sleep=sleep),
            ),
        ):
            result = demo.load(
                "https://localhost",
                None,
                {
                    "listing_id": "test-listing",
                    "actors": [{"access_token": "owner"}, {"access_token": "guest"}],
                },
                0.04,
                1,
                0.01,
            )
        self.assertEqual(result["requests"], 2)
        self.assertEqual(result["elapsed_seconds"], 0.06)
        self.assertTrue(
            all(sample["offset_seconds"] < 0.04 for sample in result["samples"])
        )


class ResourceTest(unittest.TestCase):
    def test_default_origin_matches_release_stand(self):
        with (
            patch(
                "sys.argv",
                ["resources.py", "--output", "out", "--sessions", "sessions"],
            ),
            patch.object(resources, "capture") as capture,
        ):
            resources.main()
        self.assertEqual(capture.call_args.args[0].origin, "https://localhost:18511")

    @staticmethod
    def rows():
        return [
            {
                "phase": phase,
                "service": service,
                "cycle": cycle,
                "cpu_total_ns": 7_000_000_000 + cycle * 500_000_000,
                "monotonic_ns": 1_000_000_000 + cycle * 5_000_000_000,
                "memory_usage_bytes": (100 + cycle * 10) * 2**20,
                "memory_swap_bytes": (20 - cycle * 5) * 2**20,
            }
            for phase in ("idle", "load")
            for service in resources.SERVICES
            for cycle in (0, 1, 2)
        ]

    def test_capture_rejects_missing_or_duplicate_service_containers(self):
        listing = [
            {
                "Id": service,
                "Labels": {
                    "com.docker.compose.project": "campus-release-test",
                    "com.docker.compose.service": service,
                },
            }
            for service in resources.SERVICES
        ]
        for containers in (listing[:-1], [*listing, listing[1]]):
            with (
                self.subTest(containers=len(containers)),
                tempfile.TemporaryDirectory() as directory,
                patch.object(resources, "Engine") as engine,
                patch.object(stand, "project_name", return_value="campus-release-test"),
            ):
                engine.return_value.get.return_value = containers
                with self.assertRaisesRegex(RuntimeError, "Exactly one running"):
                    resources.capture(SimpleNamespace(output=directory))
                engine.return_value.get.assert_called_once_with("/containers/json")
                self.assertEqual(list(Path(directory).iterdir()), [])

    def test_capture_rejects_http_load_outside_sampling_window(self):
        listing = [
            {
                "Id": service,
                "Labels": {
                    "com.docker.compose.project": "campus-release-test",
                    "com.docker.compose.service": service,
                },
            }
            for service in resources.SERVICES
        ]
        image = {
            "Id": "image",
            "Created": "now",
            "Architecture": "amd64",
            "Os": "linux",
        }
        source_hashes = {
            str(path.relative_to(stand.ROOT)): resources.hashlib.sha256(
                path.read_bytes()
            ).hexdigest()
            for path in [
                *(stand.ROOT / "backend/src").rglob("*.py"),
                stand.ROOT / "backend/uv.lock",
                stand.ROOT / "backend/pyproject.toml",
            ]
        }
        with (
            tempfile.TemporaryDirectory() as directory,
            patch.object(resources, "Engine") as engine,
            patch.object(stand, "project_name", return_value="campus-release-test"),
            patch.object(
                resources,
                "container_state",
                side_effect=lambda _, identifier: {
                    "id": identifier,
                    "image_id": "image",
                },
            ),
            patch.object(resources.subprocess, "check_output") as command,
            patch.object(resources, "host_state", return_value={}),
            patch.object(resources, "ThreadPoolExecutor") as executor,
            patch.object(
                resources,
                "time",
                SimpleNamespace(monotonic=lambda: 0, sleep=lambda duration: None),
            ),
        ):
            sessions = Path(directory) / "sessions.json"
            sessions.write_text("{}")
            engine.return_value.get.side_effect = [listing, {}, *[image] * 9]
            command.side_effect = [json.dumps(source_hashes), "commit", "compose"]
            pool = executor.return_value.__enter__.return_value
            pool.map.return_value = [{"phase": "test"}]
            pool.submit.return_value.done.return_value = False
            args = SimpleNamespace(
                output=Path(directory) / "results",
                sessions=sessions,
                warmup=0,
                idle=1,
                load=1,
                interval=1,
                origin="https://localhost",
                ca=None,
            )
            with self.assertRaisesRegex(RuntimeError, "resource sampling window"):
                resources.capture(args)
            self.assertFalse((args.output / "summary.json").exists())
            pool.submit.return_value.done.assert_called_once_with()

    def test_sample_uses_local_cgroup_memory_and_retains_engine_value(self):
        class Engine:
            def get(self, path):
                self.path = path
                return {
                    "read": "2026-12-11T13:00:00Z",
                    "cpu_stats": {"cpu_usage": {"total_usage": 5_000_000_000}},
                    "memory_stats": {"usage": 999, "limit": 4096},
                    "pids_stats": {"current": 3},
                }

        engine = Engine()
        with tempfile.TemporaryDirectory() as directory:
            cgroup = Path(directory)
            (cgroup / "memory.current").write_text("1024\n")
            (cgroup / "memory.swap.current").write_text("2048\n")
            row = resources.sample(
                engine, "api", {"id": "test-api", "cgroup_path": directory}, "idle", 0
            )
        self.assertEqual(engine.path, "/containers/test-api/stats?stream=false")
        self.assertEqual(row["cpu_total_ns"], 5_000_000_000)
        self.assertEqual(row["engine_memory_usage_bytes"], 999)
        self.assertEqual(row["memory_usage_bytes"], 1024)
        self.assertEqual(row["memory_swap_bytes"], 2048)
        self.assertEqual(row["pids"], 3)

    def test_interval_cpu_and_cgroup_memory(self):
        result = resources.summarize(self.rows())
        self.assertEqual(len(result["idle"]["services"]), 9)
        for phase in ("idle", "load"):
            self.assertEqual(
                result[phase]["services"]["api"]["cpu_mean_percent_one_core"], 10
            )
            self.assertEqual(result[phase]["services"]["api"]["memory_mean_mib"], 110)
            self.assertEqual(result[phase]["total_cpu_mean_percent_one_core"], 90)
            self.assertEqual(result[phase]["total_memory_max_sampled_mib"], 1080)
            self.assertEqual(result[phase]["services"]["api"]["swap_mean_mib"], 15)
            self.assertEqual(result[phase]["services"]["api"]["swap_max_mib"], 20)
            self.assertEqual(result[phase]["total_swap_mean_mib"], 135)
            self.assertEqual(result[phase]["total_swap_max_sampled_mib"], 180)
            self.assertEqual(result[phase]["total_memory_plus_swap_mean_mib"], 1125)
            self.assertEqual(
                result[phase]["total_memory_plus_swap_max_sampled_mib"], 1170
            )

    def test_incomplete_cycle_is_not_summarized(self):
        with self.assertRaisesRegex(ValueError, "every service exactly once"):
            resources.summarize(self.rows()[1:])

    def test_duplicate_service_is_not_summarized(self):
        rows = self.rows()
        with self.assertRaisesRegex(ValueError, "every service exactly once"):
            resources.summarize([*rows, rows[0]])

    def test_counter_reset_is_not_reported_as_negative_cpu(self):
        rows = self.rows()
        rows[1]["cpu_total_ns"] = 0
        with self.assertRaises(ValueError):
            resources.summarize(rows)

    def test_missing_samples_fail(self):
        with self.assertRaises(ValueError):
            resources.summarize([])


if __name__ == "__main__":
    unittest.main()
