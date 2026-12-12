"""Replay retained session events: python -m campus.worker.replay_sessions."""

from campus.modules.identity import replay_session_events
from campus.worker import _replay


async def replay() -> None:
    await _replay.replay_events(
        replay_session_events, __name__, "session_events_replayed"
    )


def main() -> None:
    _replay.run_replay(replay, process="session-replay")


if __name__ == "__main__":
    main()
