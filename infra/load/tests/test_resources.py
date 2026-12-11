import json
import os
import subprocess
from pathlib import Path

import pytest

SOURCE = Path(__file__).resolve().parents[1]
SERVICES = ("api", "worker", "scheduler", "postgres", "redis", "centrifugo")


@pytest.mark.parametrize("podman", [False, True])
def test_resource_sampler_normalizes_container_stats(tmp_path, podman):
    docker = tmp_path / "docker"
    stats = (
        {
            "CPU": 1,
            "MemUsage": 1024,
            "BlockInput": 0,
            "BlockOutput": 1,
            "NetInput": 2,
            "NetOutput": 3,
        }
        if podman
        else {
            "CPUPerc": "1%",
            "MemUsage": "1MiB / 1GiB",
            "BlockIO": "0B / 1B",
            "NetIO": "2B / 3B",
        }
    )
    docker.write_text(
        "#!/usr/bin/env python3\n"
        "import json, sys\n"
        f"services = {SERVICES!r}\n"
        "if sys.argv[1:3] == ['compose', 'ps']:\n"
        "    for service in services:\n"
        "        print(json.dumps({'Service': service, 'ID': service, 'Name': service}))\n"
        "elif sys.argv[1] == 'stats':\n"
        "    for service in services:\n"
        f"        stats = {stats!r}\n"
        "        print(json.dumps({'Name': service, **stats}))\n"
        "else:\n"
        "    sys.exit(17)\n"
    )
    docker.chmod(0o755)
    result = subprocess.run(
        ["bash", str(SOURCE / "resources.sh"), str(tmp_path)],
        env={**os.environ, "PATH": f"{tmp_path}:{os.environ['PATH']}"},
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 17
    rows = [
        json.loads(line)
        for line in (tmp_path / "containers.jsonl").read_text().splitlines()
    ]
    assert {row["service"] for row in rows} == set(SERVICES)
    assert all(
        all(row[key] is not None for key in ("CPUPerc", "MemUsage", "BlockIO", "NetIO"))
        for row in rows
    )
    if podman:
        assert rows[0]["BlockIO"] == {"read_bytes": 0, "write_bytes": 1}
        assert rows[0]["NetIO"] == {"rx_bytes": 2, "tx_bytes": 3}
