import json
import logging
import os
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest
import structlog
import time_machine

from campus.core.config import Settings
from campus.core.log_files import RetainedFileHandler, prune_log_files
from campus.core.logging import configure_logging, redact_personal_data

START = datetime(2027, 3, 1, 12, tzinfo=UTC)


@pytest.fixture
def log_settings(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Settings:
    monkeypatch.setattr("campus.core.log_files.socket.gethostname", lambda: "test-host")
    return Settings(log_directory=tmp_path, log_max_bytes=1024, log_backup_count=3)


def files(root: Path) -> list[Path]:
    return sorted(path for path in root.rglob("*") if path.is_file())


def records(root: Path) -> list[dict[str, Any]]:
    return [
        json.loads(line)
        for path in files(root)
        for line in path.read_text().splitlines()
    ]


def emit(handler: RetainedFileHandler, message: str) -> None:
    handler.handle(logging.makeLogRecord({"msg": message, "levelname": "INFO"}))


def put(path: Path, at: datetime, value: str = "{}\n") -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(value)
    os.utime(path, (at.timestamp(), at.timestamp()))


@pytest.mark.parametrize("process", ["api", "worker", "migrations", "session-replay"])
def test_log_processes_have_private_json_files(
    log_settings: Settings, tmp_path: Path, process: str
) -> None:
    with time_machine.travel(START, tick=False):
        handler = RetainedFileHandler(log_settings, process)
        emit(handler, "Привет\nWorld")
    [path] = files(tmp_path)
    assert path == tmp_path / process / "test-host-2027-03-01.jsonl"
    assert path.parent.stat().st_mode & 0o777 == 0o700
    assert records(tmp_path) == [{"event": "Привет\nWorld", "level": "info"}]
    assert handler.stream is None


@pytest.mark.parametrize("process", ["../api", "a/b", "/outside", "", "api\n"])
def test_invalid_process_names_cannot_escape_log_root(
    log_settings: Settings, process: str
) -> None:
    with pytest.raises(ValueError, match="Invalid log process"):
        RetainedFileHandler(log_settings, process)


def test_file_sink_requires_a_directory() -> None:
    with pytest.raises(ValueError, match="CAMPUS_LOG_DIRECTORY"):
        RetainedFileHandler(Settings(), "api")


def test_size_rotation_uses_encoded_bytes_and_limits_total_files(
    log_settings: Settings, tmp_path: Path
) -> None:
    with time_machine.travel(START, tick=False):
        handler = RetainedFileHandler(log_settings, "worker")
        for index in range(12):
            emit(handler, f"{index}:" + "Я" * 300)
    paths = files(tmp_path)
    assert len(paths) == 3
    assert all(path.stat().st_size <= log_settings.log_max_bytes for path in paths)
    assert {record["event"].split(":")[0] for record in records(tmp_path)} == {
        "9",
        "10",
        "11",
    }


def test_supplied_json_formatter_redacts_personal_data_across_rotation(
    log_settings: Settings, tmp_path: Path
) -> None:
    with time_machine.travel(START, tick=False):
        handler = RetainedFileHandler(log_settings, "api")
        handler.setFormatter(
            structlog.stdlib.ProcessorFormatter(
                processors=[
                    structlog.stdlib.ProcessorFormatter.remove_processors_meta,
                    redact_personal_data,
                    structlog.processors.JSONRenderer(),
                ]
            )
        )
        for _ in range(20):
            emit(handler, "User student@university.example " + "x" * 300)
    assert len(files(tmp_path)) == log_settings.log_backup_count
    assert records(tmp_path)
    for record in records(tmp_path):
        assert "student@university.example" not in record["event"]
        assert "[redacted]" in record["event"]


def test_oversized_record_becomes_valid_json_warning(
    log_settings: Settings, tmp_path: Path
) -> None:
    with time_machine.travel(START, tick=False):
        handler = RetainedFileHandler(log_settings, "api")
        emit(handler, "Ж" * 1000)
    assert records(tmp_path) == [{"event": "log_record_too_large", "level": "warning"}]
    assert sum(path.stat().st_size for path in files(tmp_path)) <= 1024


def test_rotation_switches_on_utc_day_and_counts_files_across_restarts(
    log_settings: Settings, tmp_path: Path
) -> None:
    with time_machine.travel(START, tick=False) as travel:
        for day in range(6):
            handler = RetainedFileHandler(log_settings, "scheduler")
            emit(handler, str(day))
            handler.close()
            travel.shift(timedelta(days=1))
    assert [path.name for path in files(tmp_path)] == [
        "test-host-2027-03-04.jsonl",
        "test-host-2027-03-05.jsonl",
        "test-host-2027-03-06.jsonl",
    ]
    assert {record["event"] for record in records(tmp_path)} == {"3", "4", "5"}


def test_scheduled_pruning_removes_boundary_and_older_files_only(
    log_settings: Settings, tmp_path: Path
) -> None:
    cutoff = START - timedelta(days=30)
    paths = [
        tmp_path / "worker" / f"host-2027-01-{day:02}.jsonl" for day in range(1, 5)
    ]
    for path, age in zip(
        paths,
        [
            timedelta(seconds=-1),
            timedelta(),
            timedelta(microseconds=1),
            timedelta(days=1),
        ],
        strict=True,
    ):
        put(path, cutoff + age)
    with time_machine.travel(START, tick=False):
        assert prune_log_files(log_settings) == {"files": 2, "bytes": 6}
        assert prune_log_files(log_settings) == {"files": 0, "bytes": 0}
    assert files(tmp_path) == paths[2:]


def test_idle_file_is_closed_deleted_and_recreated_on_next_write(
    log_settings: Settings, tmp_path: Path
) -> None:
    with time_machine.travel(START, tick=False) as travel:
        handler = RetainedFileHandler(log_settings, "api")
        emit(handler, "old")
        travel.shift(timedelta(days=30))
        assert prune_log_files(log_settings) == {"files": 1, "bytes": 34}
        assert files(tmp_path) == []
        emit(handler, "new")
    assert records(tmp_path) == [{"event": "new", "level": "info"}]
    assert handler.stream is None


def test_cleanup_handles_all_processes_without_touching_unrelated_files(
    log_settings: Settings, tmp_path: Path
) -> None:
    old = START - timedelta(days=31)
    for process in ("api", "migrations", "telegram-poller"):
        put(tmp_path / process / "host-2027-01-01.jsonl", old)
        put(tmp_path / process / "host-2027-01-01.jsonl.1", old)
    unrelated = tmp_path / "api" / "notes.txt"
    put(unrelated, old)
    directory = tmp_path / "worker" / "host-2027-01-01.jsonl"
    directory.mkdir(parents=True)
    symlink = tmp_path / "api" / "host-2027-01-01.jsonl.2"
    symlink.symlink_to(unrelated)
    with time_machine.travel(START, tick=False):
        assert prune_log_files(log_settings) == {"files": 6, "bytes": 18}
    assert unrelated.exists()
    assert directory.is_dir()
    assert symlink.is_symlink()


def test_no_file_sink_or_missing_directory_has_no_fake_deletions(
    tmp_path: Path,
) -> None:
    assert prune_log_files(Settings()) == {"files": 0, "bytes": 0}
    assert prune_log_files(Settings(log_directory=tmp_path / "missing")) == {
        "files": 0,
        "bytes": 0,
    }


def test_one_segment_budget_never_keeps_old_backup(tmp_path: Path) -> None:
    settings = Settings(log_directory=tmp_path, log_max_bytes=1024, log_backup_count=1)
    with time_machine.travel(START, tick=False):
        handler = RetainedFileHandler(settings, "api")
        for _ in range(5):
            emit(handler, "x" * 800)
    assert len(files(tmp_path)) == 1
    assert len(records(tmp_path)) == 1


@pytest.mark.parametrize("log_format", ["json", "console"])
def test_configured_file_sink_is_always_json_and_redacted(
    log_settings: Settings,
    tmp_path: Path,
    log_format: str,
    capsys: pytest.CaptureFixture[str],
) -> None:
    settings = log_settings.model_copy(update={"log_format": log_format})
    with time_machine.travel(START, tick=False):
        configure_logging(settings, process="api")
        structlog.get_logger("campus.test").info(
            "event", email="student@university.example"
        )
        logging.getLogger("uvicorn.error").warning("bad %s", "user@university.example")
        try:
            raise ValueError("student@university.example")
        except ValueError:
            structlog.get_logger("campus.test").exception("failed")
    output = capsys.readouterr().out
    assert "student@" not in output
    assert "user@" not in output
    stored = records(tmp_path)
    assert [record["event"] for record in stored] == [
        "event",
        "bad [redacted]",
        "failed",
    ]
    assert stored[0]["email"] == "[redacted]"
    assert stored[0]["process"] == "api"
    assert stored[0]["timestamp"].endswith("Z")
    assert stored[2]["exception"][0]["exc_type"] == "ValueError"
    assert "locals" not in stored[2]["exception"][0]["frames"][-1]


def test_parallel_sinks_and_pruning_preserve_complete_json_lines(
    log_settings: Settings, tmp_path: Path
) -> None:
    first = RetainedFileHandler(log_settings, "worker")
    second = RetainedFileHandler(log_settings, "worker")
    with ThreadPoolExecutor(max_workers=3) as executor:
        futures = [
            executor.submit(emit, handler, f"record {index}")
            for index in range(100)
            for handler in (first, second)
        ]
        pruning = executor.submit(prune_log_files, log_settings)
        for future in futures:
            future.result()
        pruning.result()
    assert len(files(tmp_path)) <= log_settings.log_backup_count
    assert all(
        path.stat().st_size <= log_settings.log_max_bytes for path in files(tmp_path)
    )
    assert records(tmp_path)
    assert first.stream is second.stream is None
