"""Replay retained consent events: python -m campus.worker.replay_consents."""

from campus.modules.identity import replay_consent_events
from campus.worker import _replay


async def replay() -> None:
    await _replay.replay_events(
        replay_consent_events, __name__, "consent_events_replayed"
    )


def main() -> None:
    _replay.run_replay(replay, process="consent-replay")


if __name__ == "__main__":
    main()
