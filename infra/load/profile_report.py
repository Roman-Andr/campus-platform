"""Join generator, worker and stand egress timings for synthetic probes."""

import json
import math
import sys
from pathlib import Path

directory = Path(sys.argv[1])


def rows(name):
    return [json.loads(line) for line in (directory / name).read_text().splitlines()]


samples = rows("samples.jsonl")
started = {row["client_id"]: row["observed"] for row in samples if row["kind"] == "delivery_start"}
received = {row["client_id"]: row for row in samples if row["kind"] == "delivery"}
worker = {row["client_id"]: row for row in rows("worker.jsonl")}
egress = {}
for row in rows("egress.jsonl"):
    egress.setdefault(row["client_id"], []).append(row["observed"])

assert started and started.keys() == received.keys() <= worker.keys() & egress.keys()
probes = []
for client_id, began in started.items():
    handler = worker[client_id]
    arrived = received[client_id]["observed"]
    forwarded = max(stamp for stamp in egress[client_id] if stamp <= arrived)
    probes.append(
        {
            "post_start_to_enqueue": handler["queued"] - began,
            "outbox_enqueue_to_claim": handler["claimed"] - handler["queued"],
            "worker_claim_to_publish": handler["publish_started"] - handler["claimed"],
            "publish_to_egress": forwarded - handler["publish_started"],
            "publish_api_round_trip": handler["publish_ack"] - handler["publish_started"],
            "websocket_egress_to_peer": arrived - forwarded,
            "post_start_to_peer": received[client_id]["seconds"],
        }
    )


def milliseconds(seconds):
    return round(seconds * 1000, 3)


def summarize(name):
    ordered = sorted(probe[name] for probe in probes)
    return {
        "p95": milliseconds(ordered[math.ceil(len(ordered) * 0.95) - 1]),
        "max": milliseconds(ordered[-1]),
    }


print(json.dumps({
    "deliveries": len(probes),
    "retried_probes": sum(worker[key]["attempt"] > 1 for key in started),
    "stage_ms": {name: summarize(name) for name in probes[0]},
    "slowest_probe_ms": {name: milliseconds(value) for name, value in
                         max(probes, key=lambda probe: probe["post_start_to_peer"]).items()},
}, indent=2))
