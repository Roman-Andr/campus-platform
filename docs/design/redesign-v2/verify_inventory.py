"""Validate the design inventory against the current Flutter screen classes."""

import json
import re
from collections import Counter
from pathlib import Path


def check_ids(label: str, ids: list[str], expected: set[str]) -> None:
    duplicates = sorted(key for key, count in Counter(ids).items() if count > 1)
    missing = sorted(expected - set(ids))
    stale = sorted(set(ids) - expected)
    if duplicates or missing or stale:
        raise SystemExit(
            f"{label}: duplicate IDs {duplicates}; missing IDs {missing}; stale IDs {stale}"
        )


def table_rows(text: str) -> list[list[str]]:
    return [
        [cell.strip() for cell in line.strip("|").split("|")]
        for line in text.splitlines()
        if line.startswith("| ") and not re.match(r"\| (?:ID|---)", line)
    ]


def main() -> None:
    design = Path(__file__).resolve().parent
    repo = design.parents[2]
    catalog = json.loads((design / "screen-catalog.json").read_text())
    snapshot = json.loads((design / "code-inventory.json").read_text())
    actual = set()
    for path in (repo / "app/lib").rglob("*.dart"):
        if "generated" not in path.parts and not path.name.endswith(".g.dart"):
            actual.update(
                re.findall(
                    r"^(?:(?:base|final|sealed|interface) )?class ([A-Z]\w*Screen)\b",
                    path.read_text(),
                    re.MULTILINE,
                )
            )
    mapped = set()
    ids = []
    required = [
        "id",
        "title",
        "entry",
        "layout",
        "primary",
        "secondary",
        "specialStates",
        "permissions",
        "components",
        "adaptive",
        "motion",
        "issue",
    ]
    for screen in catalog["screens"]:
        ids.append(screen["id"])
        missing = [field for field in required if not screen.get(field)]
        if missing:
            raise SystemExit(f"Incomplete screen {screen['id']}: {missing}")
        mapped.update(screen["sourceClasses"])
    if len(ids) != len(set(ids)):
        raise SystemExit("Duplicate screen IDs")
    if actual != mapped:
        raise SystemExit(
            f"Unmapped classes: {sorted(actual - mapped)}; stale mappings: {sorted(mapped - actual)}"
        )
    initial = {row["class"] for row in snapshot["publicScreenClasses"]}
    if not initial <= mapped:
        raise SystemExit(f"Missing initial classes: {sorted(initial - mapped)}")
    expected = set(ids)
    registry = (design / "screens.md").read_text()
    check_ids(
        "Registry table",
        [row[0] for row in table_rows(registry.split("\n## ", 1)[0])],
        expected,
    )
    check_ids(
        "Registry sections",
        re.findall(r"^## ([\w-]+) · ", registry, re.MULTILINE),
        expected,
    )
    acceptance = (design / "verification/acceptance.md").read_text()
    matrix = acceptance.split("## Coverage matrix\n", 1)[1].split("\n## ", 1)[0]
    rows = table_rows(matrix)
    check_ids("Coverage matrix", [row[0] for row in rows], expected)
    families = {screen["id"]: screen for screen in catalog["screens"]}
    for row in rows:
        if len(row) != 4 or not all(row):
            raise SystemExit(f"Incomplete coverage row: {row}")
        classes = re.findall(r"`(\w+Screen)`", row[1])
        check_ids(
            f"Coverage classes for {row[0]}",
            classes,
            set(families[row[0]]["sourceClasses"]),
        )
        tests = re.findall(r"`([^`]+_test\.dart)`", row[2])
        if not tests:
            raise SystemExit(f"Missing test references for {row[0]}")
        for test in tests:
            if not (repo / "app/test" / test).is_file():
                raise SystemExit(f"Missing test file for {row[0]}: {test}")
    print(
        f"Verified {len(initial)} original and {len(actual - initial)} added "
        f"public screen classes across {len(ids)} design families, "
        "registry entries and coverage rows (inventory, not test execution)."
    )


if __name__ == "__main__":
    main()
