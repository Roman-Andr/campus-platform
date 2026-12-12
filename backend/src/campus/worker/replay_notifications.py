"""Replay retained notification events: python -m campus.worker.replay_notifications."""

from campus.modules.notifications import replay_notification_events
from campus.worker import _replay


async def replay() -> None:
    await _replay.replay_events(
        replay_notification_events, __name__, "notification_events_replayed"
    )


def main() -> None:
    _replay.run_replay(replay, process="notification-replay")


if __name__ == "__main__":
    main()
