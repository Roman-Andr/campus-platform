import json
import os
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import demo
import resources
import stand


class StandTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.private = Path(temporary.name) / "private"
        self.environment = self.private / ".env"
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


class ResourceTest(unittest.TestCase):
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
