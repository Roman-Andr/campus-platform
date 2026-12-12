"""Exercise deployment ordering and rollback with an isolated Git repository."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parent


class StageTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.remote = self.root / "remote"
        self.remote.mkdir()
        self.git("init", "-b", "main")
        self.git("config", "user.name", "Stage fixture")
        self.git("config", "user.email", "stage@example.com")
        (self.remote / "infra" / "caddy").mkdir(parents=True)
        (self.remote / "infra" / "compose.yaml").write_text("services: {}\n")
        (self.remote / "infra" / "caddy" / "Caddyfile").touch()
        self.git("add", ".")
        self.git("commit", "-m", "feat: first release")
        self.git("tag", "v0.2.0")

        scripts = self.root / "bin"
        scripts.mkdir()
        for script in ("deploy.sh", "compose.sh"):
            shutil.copy(SCRIPTS / script, scripts)
        self.script = scripts / "deploy.sh"
        self.fake(scripts / "update-download.sh", "exit 0\n")
        self.fake(
            scripts / "build-web.sh",
            'test -s "$1/infra/.env" && test -s "$1/infra/caddy/Caddyfile"\n',
        )
        self.fake(scripts / "curl", "echo '{\"status\":\"ok\"}'\n")
        self.fake(
            scripts / "docker",
            """printf '%s %s\n' "$CAMPUS_BACKEND_IMAGE" "$*" >> "$TEST_LOG"
case "$*" in
    *pg_dump*) echo checkpoint ;;
    *pg_restore*) test "$(cat)" = checkpoint ;;
    *"run --rm --no-deps -T migrate campus-seed"*)
        test "${FAIL_SEED:-0}" = 0 ;;
esac
""",
        )
        self.stage = self.root / "stage"
        config = self.stage / "config"
        config.mkdir(parents=True)
        for name in (".env", "compose.stage.yaml", "Caddyfile"):
            (config / name).write_text(f"Local {name}\n")
        self.log = self.root / "compose.log"
        self.env = {
            **os.environ,
            "CAMPUS_STAGE_ROOT": str(self.stage),
            "STAGE_GIT_URL": str(self.remote),
            "STAGE_WEB_ORIGIN": "https://fixture.example",
            "PATH": f"{scripts}:{os.environ['PATH']}",
            "TEST_LOG": str(self.log),
        }

    def git(self, *args):
        return subprocess.check_output(
            ["git", *args], cwd=self.remote, text=True, stderr=subprocess.PIPE
        ).strip()

    @staticmethod
    def fake(path, body):
        path.write_text(f"#!/usr/bin/env bash\nset -eu\n{body}")
        path.chmod(0o755)

    def deploy(self, *args, fail_seed=False, success=True):
        result = subprocess.run(
            [self.script, *args],
            env={**self.env, "FAIL_SEED": str(int(fail_seed))},
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        return result

    def test_activation_and_rollback(self):
        self.deploy()
        active = (self.stage / "source").resolve()
        self.assertEqual((active / "SOURCE_TAG").read_text().strip(), "v0.2.0")
        self.assertEqual((active / "SOURCE_COMMIT").read_text().strip(), self.git("rev-parse", "HEAD"))
        self.assertIn("Local Caddyfile", (active / "infra/caddy/Caddyfile").read_text())

        self.git("commit", "--allow-empty", "-m", "fix: second release")
        self.git("tag", "-m", "Release", "v0.10.0")
        self.log.write_text("")
        result = self.deploy(fail_seed=True, success=False)
        self.assertIn("Recovery completed", result.stderr)
        self.assertEqual((self.stage / "source").resolve(), active)
        self.assertFalse((self.stage / "pending").exists())
        commands = self.log.read_text()
        self.assertLess(commands.index("pg_dump"), commands.index("run --rm --no-deps -T migrate"))
        self.assertLess(commands.index("campus-seed"), commands.index("pg_restore"))
        self.assertIn("up --build --wait", commands)

        self.log.write_text("")
        self.deploy()
        self.assertEqual(self.log.read_text(), "")
        self.deploy("v0.10.0")
        self.assertEqual((self.stage / "source/SOURCE_TAG").read_text().strip(), "v0.10.0")

    def render_download_page(self, destination, release):
        subprocess.run(
            [sys.executable, SCRIPTS / "render-download.py", "example/campus", release, destination],
            check=True,
        )

    def test_download_page(self):
        release = self.root / "release.json"
        release.write_text(json.dumps({
            "tag_name": "v0.10.0",
            "published_at": "2026-12-04T12:00:00Z",
            "assets": [
                {"name": "campus.apk", "size": 2 * 1024**2},
                {"name": "campus-v7a.apk", "size": 3 * 1024**2},
            ],
        }))
        destination = self.root / "download"
        destination.mkdir()
        self.render_download_page(destination, release)
        page = (destination / "index.html").read_text()
        self.assertIn("https://github.com/example/campus/releases/download/v0.10.0/campus.apk", page)
        self.assertIn(
            "https://github.com/example/campus/releases/download/v0.10.0/campus-v7a.apk",
            page,
        )
        self.assertIn("https://github.com/example/campus/releases/tag/v0.10.0", page)
        self.assertIn("data:image/png;base64,iVBOR", page)
        self.assertIn("2.0 MiB · 2026-12-04", page)
        self.assertIn("3.0 МиБ", page)

    def test_download_page_without_the_32_bit_apk(self):
        release = self.root / "release.json"
        release.write_text(json.dumps({
            "tag_name": "v0.10.0",
            "published_at": "2026-12-04T12:00:00Z",
            "assets": [{"name": "campus.apk", "size": 2 * 1024**2}],
        }))
        destination = self.root / "download"
        destination.mkdir()
        self.render_download_page(destination, release)
        page = (destination / "index.html").read_text()
        self.assertNotIn("campus-v7a.apk", page)


if __name__ == "__main__":
    unittest.main()
