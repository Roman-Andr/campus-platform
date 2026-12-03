"""Assemble the run evidence and return a failing exit status on missing checks."""

import argparse
import json
from pathlib import Path

from plan import save

TRIAL_TARGETS = {
    "accounts": 5000,
    "reads_per_second": 90,
    "writes_per_second": 9,
    "connections": 1500,
    "burst_users": 500,
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--smoke", action="store_true")
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()

    def read(filename):
        path = args.directory / filename
        return json.loads(path.read_text()) if path.is_file() else {}

    generator, database, seed = map(
        read, ("generator.json", "database.json", "seed.json")
    )
    report = {
        "mode": "smoke" if args.smoke else "acceptance",
        "generator": generator,
        "database": database,
        "seed": seed,
        "errors": [],
    }
    errors = report["errors"]
    for name, section in (
        ("generator", generator),
        ("database", database),
        ("seed", seed),
    ):
        if not section:
            errors.append(f"{name} evidence is missing")
        errors.extend(section.get("errors", []))
    for name in (
        "samples.jsonl",
        "burst.json",
        "prometheus.json",
        "containers.jsonl",
        "postgres.jsonl",
    ):
        path = args.directory / name
        if not path.is_file() or path.stat().st_size == 0:
            errors.append(f"{name} is missing or empty")
    if seed.get("accounts") != generator.get("load", {}).get("accounts"):
        errors.append("seed volume and load plan disagree")
    if not args.smoke:
        errors.extend(generator.get("threshold_misses", []))
        for key, value in TRIAL_TARGETS.items():
            if generator.get("load", {}).get(key) != value:
                errors.append(f"{key} must be {value} for acceptance")
        topology = read("topology.json")
        report["topology"] = topology
        if (
            not topology.get("stand")
            or not topology.get("generator")
            or topology.get("stand") == topology.get("generator")
            or not topology.get("configuration")
        ):
            errors.append(
                "record separate hosts and the non-secret deployment configuration"
            )
        if errors and not topology.get("defect_issues"):
            errors.append("record separate issue links for measured acceptance defects")
    report["passed"] = not errors
    save(args.directory / "report.json", report)
    print(f"{report['mode']}: {'passed' if not errors else 'failed'}")
    for error in errors:
        print(f"- {error}")
    return bool(errors)


if __name__ == "__main__":
    raise SystemExit(main())
