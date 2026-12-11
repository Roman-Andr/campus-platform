"""Bounded JSON log files, rotated by UTC day and encoded size."""

import fcntl
import json
import logging
import os
import re
import socket
from collections.abc import Iterator
from contextlib import contextmanager
from datetime import datetime
from logging.handlers import RotatingFileHandler
from pathlib import Path

from campus.core import clock
from campus.core.config import Settings

_PROCESS_NAME = re.compile(r"[a-z][a-z0-9_-]*")
_LOG_NAME = re.compile(
    r"[A-Za-z0-9][A-Za-z0-9_.-]*-\d{4}-\d{2}-\d{2}\.jsonl(?:\.[1-9]\d*)?"
)
_OVERSIZED = '{"event":"log_record_too_large","level":"warning"}\n'


@contextmanager
def _directory_lock(directory: Path) -> Iterator[None]:
    descriptor = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(descriptor, fcntl.LOCK_EX)
        yield
    finally:
        os.close(descriptor)


def _prune(
    settings: Settings, directory: Path, *, keep: Path | None = None
) -> dict[str, int]:
    report = {"files": 0, "bytes": 0}
    if not directory.is_dir():
        return report
    cutoff = (clock.now() - settings.log_retention).timestamp()
    files = []
    for path in directory.iterdir():
        if _LOG_NAME.fullmatch(path.name) is None or path.is_symlink():
            continue
        try:
            stat = path.stat()
        except FileNotFoundError:
            continue
        if path.is_file():
            files.append((path, stat))
    files.sort(key=lambda item: (item[0] == keep, item[1].st_mtime), reverse=True)
    retained = 0
    for path, stat in files:
        if path == keep or (
            stat.st_mtime > cutoff and retained < settings.log_backup_count
        ):
            retained += 1
            continue
        try:
            path.unlink()
        except FileNotFoundError:
            continue
        report["files"] += 1
        report["bytes"] += stat.st_size
    return report


def prune_log_files(settings: Settings) -> dict[str, int]:
    report = {"files": 0, "bytes": 0}
    if settings.log_directory is None:
        return report
    if not settings.log_directory.is_dir():
        return report
    for directory in settings.log_directory.iterdir():
        if (
            _PROCESS_NAME.fullmatch(directory.name) is None
            or directory.is_symlink()
            or not directory.is_dir()
        ):
            continue
        with _directory_lock(directory):
            removed = _prune(settings, directory)
        for kind, count in removed.items():
            report[kind] += count
    return report


class RetainedFileHandler(RotatingFileHandler):
    def __init__(self, settings: Settings, process: str) -> None:
        if settings.log_directory is None:
            raise ValueError("CAMPUS_LOG_DIRECTORY is required")
        if _PROCESS_NAME.fullmatch(process) is None:
            raise ValueError("Invalid log process name")
        self.settings = settings
        self.directory = settings.log_directory / process
        self.directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.hostname = re.sub(r"[^A-Za-z0-9_.-]", "_", socket.gethostname())
        super().__init__(
            self._filename(clock.now()),
            maxBytes=settings.log_max_bytes,
            backupCount=max(1, settings.log_backup_count - 1),
            encoding="utf-8",
            delay=True,
        )

    def _filename(self, now: datetime) -> Path:
        return self.directory / f"{self.hostname}-{now:%Y-%m-%d}.jsonl"

    def format(self, record: logging.LogRecord) -> str:
        if self.formatter is not None:
            return super().format(record)
        return json.dumps(
            {"event": record.getMessage(), "level": record.levelname.lower()},
            ensure_ascii=False,
        )

    def emit(self, record: logging.LogRecord) -> None:
        try:
            with _directory_lock(self.directory):
                self._emit(record)
        except Exception:
            self.handleError(record)

    def _emit(self, record: logging.LogRecord) -> None:
        now = clock.now()
        path = self._filename(now)
        self.baseFilename = str(path.absolute())
        message = self.format(record) + self.terminator
        if len(message.encode("utf-8")) > self.maxBytes:
            message = _OVERSIZED
        try:
            size = path.stat().st_size
        except FileNotFoundError:
            size = 0
        if size and size + len(message.encode("utf-8")) > self.maxBytes:
            self.doRollover()
        try:
            self.stream = self._open()
            os.fchmod(self.stream.fileno(), 0o600)
            self.stream.write(message)
            self.flush()
        finally:
            if self.stream is not None:
                self.stream.close()
                self.stream = None
        os.utime(path, (now.timestamp(), now.timestamp()))
        _prune(self.settings, self.directory, keep=path)
