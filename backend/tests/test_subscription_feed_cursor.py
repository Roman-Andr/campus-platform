from datetime import UTC, datetime, timedelta
from uuid import uuid4

import pytest
from pydantic import SecretStr

from campus.core.config import Settings
from campus.core.web import ProblemError
from campus.core.web.pagination import INVALID_CURSOR
from campus.modules.subscription_feed.cursor import (
    TimelineFilter,
    TimelinePosition,
    TimelineSource,
    decode_position,
    encode_position,
)


def test_mixed_cursor_preserves_exact_ordering_and_binds_viewer_and_filter() -> None:
    settings = Settings(
        _env_file=None,
        database_url=None,
        cursor_secret_key=SecretStr("synthetic-subscription-feed-cursor-secret"),
    )
    viewer = uuid4()
    now = datetime(2026, 12, 13, 13, 0, 0, 345678, tzinfo=UTC)
    position = TimelinePosition(
        now, now - timedelta(microseconds=1), uuid4(), TimelineSource.POLL
    )
    token = encode_position(settings, viewer, TimelineFilter.ALL, position)
    assert (
        decode_position(settings, viewer, TimelineFilter.ALL, token, now=now)
        == position
    )
    for another_viewer, mode, value, at in (
        (uuid4(), TimelineFilter.ALL, token, now),
        (viewer, TimelineFilter.PAGES, token, now),
        (viewer, TimelineFilter.ALL, token[:-4], now),
        (viewer, TimelineFilter.ALL, token + "!", now),
        (viewer, TimelineFilter.ALL, token * 4, now),
        (viewer, TimelineFilter.ALL, token, now - timedelta(microseconds=1)),
        (
            viewer,
            TimelineFilter.ALL,
            token,
            now + settings.feed_snapshot_ttl + timedelta(seconds=1),
        ),
    ):
        with pytest.raises(ProblemError) as error:
            decode_position(settings, another_viewer, mode, value, now=at)
        assert error.value.problem_type == INVALID_CURSOR
