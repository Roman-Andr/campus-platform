"""Exercise the real Locust sessions without monkey-patching the pytest process."""

import os
import subprocess
import sys
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[1]


def test_steady_transport_and_burst_connections(tmp_path):
    subprocess.run(
        [sys.executable, __file__, str(tmp_path)],
        env={**os.environ, "PYTHONPATH": str(SOURCE)},
        check=True,
        timeout=30,
    )


def probe(output):
    from collections import defaultdict
    from io import StringIO
    from types import SimpleNamespace
    from unittest.mock import patch

    from gevent.pywsgi import WSGIServer
    from plan import Load, save
    from run import Trial

    calls = defaultdict(list)

    def serve(env, start_response):
        actor = env["HTTP_AUTHORIZATION"].removeprefix("Bearer ")
        calls[actor].append((env["REMOTE_PORT"], env.get("HTTP_COOKIE")))
        start_response(
            "200 OK",
            [
                ("Content-Type", "application/json"),
                ("Set-Cookie", f"actor={actor}; Path=/"),
            ],
        )
        if env["REQUEST_METHOD"] == "GET":
            return [b'{"title":"Synthetic peak registration event"}']
        return [b'{"result":"registered"}']

    server = WSGIServer(("127.0.0.1", 0), serve, log=None)
    server.start()
    os.environ.update(
        LOAD_API_URL=f"http://127.0.0.1:{server.server_port}",
        LOAD_API_METRICS_URLS="unused",
        LOAD_PROMETHEUS_URL="unused",
        LOAD_WEBSOCKET_URL="unused",
    )
    args = SimpleNamespace(
        manifest=output / "manifest.json", tokens=output / "tokens.json", output=output
    )
    load = Load.read(SOURCE / "smoke.toml")
    actors = [f"actor{i}" for i in range(load.burst_users)]
    save(
        args.manifest,
        {
            "load": vars(load),
            "contenders": actors,
            "commit": "a" * 40,
            "peak": "event",
            "reads": dict.fromkeys(actors, "event"),
            "pairs": [],
        },
    )
    save(args.tokens, {actor: actor for actor in actors})
    trial = Trial(args)
    trial.raw = StringIO()
    try:
        started = []
        trial.lag = 0
        with patch("run.monotonic", return_value=2.5):
            trial.dispatch(started.append, 42, due=2)
        assert started == [42]
        assert trial.lag == 0.5

        for actor in actors * 2:
            with trial.request(actor, "GET", "/listings", "feed") as response:
                assert response.status_code == 200
        assert len({port for group in calls.values() for port, _ in group}) == 1
        for actor in actors:
            assert [cookie for _, cookie in calls[actor]] == [None, f"actor={actor}"]

        calls.clear()
        trial.close_http()
        trial.burst()
        assert not trial.errors
        assert len({calls[actor][0][0] for actor in actors}) == len(actors)
        for actor in actors:
            assert len(calls[actor]) == 3
            assert len({port for port, _ in calls[actor]}) == 1
    finally:
        trial.close_http()
        server.stop()


if __name__ == "__main__":
    probe(Path(sys.argv[1]))
