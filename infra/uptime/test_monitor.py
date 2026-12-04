"""Exercise the observer on loopback and a synthetic calendar month."""

import json
import sqlite3
import subprocess
import sys
import unittest
from contextlib import closing
from dataclasses import replace
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Event, Thread
from unittest.mock import patch

import monitor

HERE = Path(__file__).resolve().parent


class HealthHandler(BaseHTTPRequestHandler):
    def log_message(self, *_args):
        pass

    def do_GET(self):
        if self.server.delay:
            self.server.stop_delay.wait(5)
            return
        status, body = self.server.response
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


class ObserverTest(unittest.TestCase):
    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.database = self.root / "history.sqlite3"
        self.settings = replace(
            monitor.Settings.load(HERE / "monitor.example.toml"),
            telegram_retry_minutes=2,
        )

    def start_api(self, port=0):
        server = ThreadingHTTPServer(("127.0.0.1", port), HealthHandler)
        server.response = (200, b'{"status":"ok"}')
        server.delay = False
        server.stop_delay = Event()
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()

        def stop():
            server.stop_delay.set()
            server.shutdown()
            server.server_close()
            thread.join()

        return server, stop

    def test_api_loss_and_recovery_with_persisted_queue(self):
        server, stop = self.start_api()
        port = server.server_port
        settings = replace(
            self.settings, health_url=f"http://127.0.0.1:{port}/api/v1/health"
        )
        attempts = []

        def send(message):
            attempts.append(message)
            return len(attempts) > 1

        def tick(minute):
            # Each invocation reopens the persisted database, as with the oneshot service.
            return monitor.observe(self.database, settings, minute, send)

        try:
            self.assertEqual(tick(100), 0)
        finally:
            stop()

        with self.assertLogs(level="WARNING") as captured:
            self.assertEqual(tick(101), 3)
        self.assertIn("incident remains queued", captured.output[0])
        self.assertEqual(tick(102), 3)
        self.assertEqual(len(attempts), 1)
        self.assertEqual(tick(103), 3)
        self.assertEqual(attempts[0], attempts[1])

        server, stop = self.start_api(port)
        try:
            server.response = (302, b'{"status":"ok"}')
            self.assertEqual(tick(104), 3)
            server.response = (200, b"<html>Proxy fallback</html>")
            self.assertEqual(tick(105), 3)
            server.response = (200, b'{"status":"ok"}')
            self.assertEqual(tick(106), 0)
            self.assertEqual(tick(108), 0)  # Missing minute breaks the recovery streak.
            self.assertEqual(tick(108), 0)  # A manual duplicate cannot count twice.
            self.assertEqual(len(attempts), 2)
            self.assertEqual(tick(109), 0)
            self.assertEqual(tick(110), 0)
        finally:
            stop()

        self.assertEqual(len(attempts), 3)
        self.assertIn("Campus API recovery", attempts[-1])
        with closing(sqlite3.connect(self.database)) as db:
            self.assertEqual(
                db.execute(
                    "SELECT minute, result FROM samples ORDER BY minute"
                ).fetchall(),
                [
                    (100, "ok"),
                    (101, "network"),
                    (102, "network"),
                    (103, "network"),
                    (104, "http"),
                    (105, "http"),
                    (106, "ok"),
                    (108, "ok"),
                    (109, "ok"),
                    (110, "ok"),
                ],
            )
            self.assertEqual(
                db.execute(
                    "SELECT minute, kind, delivered FROM alerts ORDER BY minute"
                ).fetchall(),
                [(101, "incident", 1), (109, "recovery", 1)],
            )
        print(
            "API loss/restart: 10 stored probes, one incident and one confirmed recovery"
        )

    def test_tls_and_timeout(self):
        server, stop = self.start_api()
        try:
            url = f"http://127.0.0.1:{server.server_port}/api/v1/health"
            tls = replace(self.settings, health_url=url.replace("http:", "https:", 1))
            self.assertEqual(monitor.probe(tls), ("tls", None))
            server.delay = True
            slow = replace(self.settings, health_url=url, probe_timeout_seconds=1)
            self.assertEqual(monitor.probe(slow), ("timeout", None))
        finally:
            stop()

    def test_telegram_requires_ack_and_hides_credentials_from_argv(self):
        token, chat = "123:synthetic", "-456789"
        (self.root / "telegram-token").write_text(token)
        (self.root / "telegram-chat-id").write_text(chat)
        with patch.object(monitor, "transfer") as transfer:
            transfer.side_effect = [(0, 200, b'{"ok":false}'), (0, 200, b'{"ok":true}')]
            self.assertFalse(monitor.telegram(2, self.root, "Campus API incident"))
            self.assertTrue(monitor.telegram(2, self.root, "Campus API incident"))
            self.assertEqual(transfer.call_args.args, (2, "--config", "-"))
            config = transfer.call_args.kwargs["config"]
            self.assertIn(b"sendMessage", config)
            self.assertIn(b"text=Campus+API+incident", config)

    def test_monthly_budget_boundaries_and_missing_samples(self):
        april, may = monitor.month_bounds("2026-04")
        _, june = monitor.month_bounds("2026-05")
        march, _ = monitor.month_bounds("2026-03")
        _, march_end = monitor.month_bounds("2026-02")
        february, _ = monitor.month_bounds("2026-02")
        with closing(sqlite3.connect(self.database)) as db, db:
            db.executescript(monitor.SCHEMA)
            db.executemany(
                "INSERT INTO samples VALUES (?, ?, NULL)",
                (
                    (minute, "http" if minute < start + down else "ok")
                    for start, end, down in (
                        (february, march_end, 404),
                        (april, may, 432),
                        (may, june, 433),
                    )
                    for minute in range(start, end)
                ),
            )

        command = [
            sys.executable,
            str(HERE / "monitor.py"),
            "report",
            "--database",
            str(self.database),
        ]
        result = json.loads(subprocess.check_output([*command, "2026-04"]))
        self.assertEqual(result["unavailable_minutes"], 432)
        self.assertEqual(result["availability_lower_percent"], 99)
        self.assertEqual(result["objective"], "met")

        with closing(sqlite3.connect(self.database)) as db, db:
            db.execute(
                "UPDATE samples SET result = 'http' WHERE minute = ?", (april + 432,)
            )
        self.assertEqual(
            monitor.monthly_report(self.database, "2026-04")["objective"], "not_met"
        )
        longer = monitor.monthly_report(self.database, "2026-05")
        self.assertGreater(longer["availability_lower_percent"], 99)
        self.assertEqual(longer["objective"], "not_met")
        shorter = monitor.monthly_report(self.database, "2026-02")
        self.assertEqual(shorter["downtime_budget_minutes"], 403)
        self.assertEqual(shorter["objective"], "not_met")
        missing = monitor.monthly_report(self.database, "2026-03")
        self.assertEqual(missing["unobserved_minutes"], april - march)
        self.assertEqual(missing["objective"], "insufficient_data")
        print("30-day month: 432 downtime minutes pass at 99%; 433 fail")


if __name__ == "__main__":
    unittest.main(verbosity=2)
