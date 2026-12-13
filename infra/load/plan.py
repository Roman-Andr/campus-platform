"""Shared, non-secret run parameters and deterministic traffic schedule."""

import json
import tomllib
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Load:
    accounts: int
    reads_per_second: int
    writes_per_second: int
    connections: int
    burst_users: int
    warmup_seconds: int
    duration_seconds: int
    setup_seconds: int
    deadline_probes: int

    def __post_init__(self):
        if (
            any(type(value) is not int or value < 1 for value in vars(self).values())
            or self.accounts < 16
            or self.connections % 2
            or self.connections > self.accounts
            or self.burst_users >= self.accounts
            or self.duration_seconds < 75
        ):
            raise ValueError(
                "invalid load plan; need distinct accounts, paired sockets and a deadline window"
            )

    @classmethod
    def read(cls, path):
        return cls(**tomllib.loads(Path(path).read_text())["load"])


READS = (
    "feed",
    "card",
    "profile",
    "search-ru",
    "feed",
    "card",
    "profile",
    "search-en",
    "feed",
    "card",
)
WRITES = ("reserve", "respond", "message", "signup")
GAP_SECONDS = 12
RESULTS = ("registered", "queued", "full")
READ_THRESHOLD = 0.15
WRITE_THRESHOLD = 0.30
SEARCH_THRESHOLD = 0.80
DELIVERY_THRESHOLD = 1.0
BURST_THRESHOLD = 3.0
DEADLINE_THRESHOLD = 60.0
MAX_SCHEDULER_LAG = 0.25


def write_schedule(load):
    """Use globally unique write indices across warm-up and measurement."""
    count = (load.warmup_seconds + load.duration_seconds) * load.writes_per_second
    for index in range(count):
        batch, kind_index = divmod(index, len(WRITES))
        # Shift each kind to a different account before rotating every account in.
        writer = (batch + kind_index) % (load.connections // 2)
        yield WRITES[kind_index], writer


def save(path, value):
    Path(path).write_text(json.dumps(value, default=str, indent=2) + "\n")
