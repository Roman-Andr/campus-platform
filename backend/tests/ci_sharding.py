"""Partition pytest by file and verify the recorded executions before coverage."""

from __future__ import annotations

import json
import sys
from collections import Counter
from itertools import chain
from pathlib import Path
from typing import TypedDict

import pytest

MANIFEST = Path("shard-tests.json")


class Manifest(TypedDict):
    collected: list[str]
    finished: list[str]


def pytest_addoption(parser: pytest.Parser) -> None:
    parser.addoption("--ci-shard", nargs=2, type=int, metavar=("INDEX", "TOTAL"))


def pytest_configure(config: pytest.Config) -> None:
    shard = config.getoption("--ci-shard")
    if shard is None:
        return
    index, total = shard
    if not 1 <= index <= total:
        raise pytest.UsageError("--ci-shard requires 1 <= INDEX <= TOTAL")
    config.pluginmanager.register(Shard(index - 1, total))


class Shard:
    def __init__(self, index: int, total: int) -> None:
        self.index = index
        self.total = total
        self.manifest: Manifest = {"collected": [], "finished": []}

    @pytest.hookimpl(trylast=True)
    def pytest_collection_modifyitems(
        self, config: pytest.Config, items: list[pytest.Item]
    ) -> None:
        self.manifest["collected"] = [item.nodeid for item in items]
        # Place the largest files first, using collected case counts as weights.
        weights = Counter(item.path for item in items)
        loads = [0] * self.total
        assignments: dict[Path, int] = {}
        for path in sorted(weights, key=lambda path: (-weights[path], path)):
            lightest = loads.index(min(loads))
            assignments[path] = lightest
            loads[lightest] += weights[path]
        selected: list[pytest.Item] = []
        deselected: list[pytest.Item] = []
        for item in items:
            target = selected if assignments[item.path] == self.index else deselected
            target.append(item)
        items[:] = selected
        config.hook.pytest_deselected(items=deselected)

    def pytest_runtest_logfinish(self, nodeid: str) -> None:
        self.manifest["finished"].append(nodeid)

    def pytest_sessionfinish(self) -> None:
        MANIFEST.write_text(json.dumps(self.manifest), encoding="utf-8")


def verify(artifacts: Path, total: int) -> None:
    manifests: list[Manifest] = []
    for index in range(1, total + 1):
        artifact = artifacts / f"backend-shard-{index}"
        if not (artifact / "shard-coverage").is_file():
            raise SystemExit(f"Coverage data missing from shard {index}")
        manifests.append(json.loads((artifact / MANIFEST).read_text(encoding="utf-8")))
    expected = Counter(manifests[0]["collected"])
    if not expected or any(count != 1 for count in expected.values()):
        raise SystemExit("Full pytest collection is empty or contains duplicate IDs")
    for index, manifest in enumerate(manifests, start=1):
        if Counter(manifest["collected"]) != expected:
            raise SystemExit(f"Pytest collection differs on shard {index}")
    finished = Counter(chain.from_iterable(m["finished"] for m in manifests))
    if finished != expected:
        raise SystemExit(
            f"Missing tests: {list((expected - finished).elements())}\n"
            f"Extra or repeated tests: {list((finished - expected).elements())}"
        )
    print(f"Verified {len(expected)} test cases exactly once across {total} shards")  # noqa: T201


if __name__ == "__main__":
    verify(Path(sys.argv[1]), int(sys.argv[2]))
