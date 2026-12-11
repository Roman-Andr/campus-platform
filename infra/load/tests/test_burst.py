import json
import os
import subprocess
import sys
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[1]


def test_target_burst_replays_500_distinct_attempts(tmp_path):
    result = subprocess.run(
        [
            sys.executable,
            "-c",
            """
import sys
from collections import defaultdict
from contextlib import contextmanager
from pathlib import Path

from plan import Load
from run import Trial

source, output = map(Path, sys.argv[1:])
trial = Trial.__new__(Trial)
trial.load = Load.read(source / "trial.toml")
trial.output = output
trial.manifest = {"contenders": [f"student-{i}" for i in range(500)], "peak": "event"}
trial.summary, trial.errors, trial.threshold_misses = {}, [], []
attempts = defaultdict(list)

class Response:
    status_code = 200
    def json(self):
        return {"title": "Synthetic peak registration event", "result": "registered"}
    def failure(self, message):
        raise AssertionError(message)

@contextmanager
def request(actor, method, path, operation, **kwargs):
    if method == "POST":
        attempts[actor].append((kwargs["headers"]["Idempotency-Key"], kwargs["json"]))
    yield Response()

trial.request = request
trial.burst()
assert not trial.errors and not trial.threshold_misses
assert set(attempts) == set(trial.manifest["contenders"])
assert all(len(rows) == 2 and rows[0] == rows[1] for rows in attempts.values())
assert len({rows[0][0] for rows in attempts.values()}) == 500
assert trial.summary["burst"]["attempts"] == 500
""",
            str(SOURCE),
            str(tmp_path),
        ],
        env={**os.environ, "PYTHONPATH": str(SOURCE)},
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 0, result.stderr
    rows = json.loads((tmp_path / "burst.json").read_text())
    assert len(rows) == 500
    assert all(row["replay_match"] for row in rows)
