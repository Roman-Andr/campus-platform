"""The retained-event CLI lifecycle, isolated from real stores and replay."""

import asyncio
from collections.abc import AsyncIterator, Callable
from contextlib import AbstractAsyncContextManager, asynccontextmanager, nullcontext
from types import ModuleType
from unittest.mock import MagicMock

import pytest
from sqlalchemy.ext.asyncio import AsyncSession

from campus.core.config import Settings
from campus.worker import replay_consents, replay_notifications, replay_sessions


@pytest.mark.parametrize(
    ("program", "domain"),
    [
        (replay_consents, "consent"),
        (replay_notifications, "notification"),
        (replay_sessions, "session"),
    ],
)
@pytest.mark.parametrize(
    "failure",
    [None, RuntimeError, asyncio.CancelledError],
    ids=["success", "error", "cancelled"],
)
def test_replay_command_lifecycle(
    program: ModuleType,
    domain: str,
    failure: type[BaseException] | None,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    # The same synthetic boundaries also verify the unrefactored commands.
    boundary: ModuleType = getattr(program, "_replay", program)
    steps: list[object] = []
    settings = Settings()
    session = MagicMock(spec=AsyncSession)

    class Engine:
        async def dispose(self) -> None:
            steps.append("dispose")

    engine = Engine()

    @asynccontextmanager
    async def transaction() -> AsyncIterator[None]:
        steps.append("begin")
        try:
            yield
        except BaseException:
            steps.append("rollback")
            raise
        else:
            steps.append("commit")

    @asynccontextmanager
    async def open_session() -> AsyncIterator[AsyncSession]:
        steps.append("session")
        try:
            yield session
        finally:
            steps.append("close")

    async def fake_replay(received: AsyncSession) -> int:
        assert received is session
        steps.append("replay")
        if failure is not None:
            raise failure("synthetic failure")
        return 7

    def get_settings() -> Settings:
        steps.append("settings")
        return settings

    def configure(received: Settings, *, process: str) -> None:
        assert received is settings
        steps.append(("configure", process))

    def create_engine(received: Settings) -> Engine:
        assert received is settings
        steps.append("engine")
        return engine

    def create_session_factory(
        received: Engine,
    ) -> Callable[[], AbstractAsyncContextManager[AsyncSession]]:
        assert received is engine
        steps.append("factory")
        return open_session

    class Logger:
        def info(self, event: str, *, count: int) -> None:
            steps.append(("log", event, count))

    def get_logger(name: str) -> Logger:
        steps.append(("logger", name))
        return Logger()

    session.begin.side_effect = transaction
    for name, patch in (
        ("get_settings", get_settings),
        ("configure_observability", configure),
        ("create_engine", create_engine),
        ("create_session_factory", create_session_factory),
    ):
        monkeypatch.setattr(boundary, name, patch)
    monkeypatch.setattr(boundary.modules, "import_all", lambda: steps.append("import"))
    monkeypatch.setattr(boundary.structlog, "get_logger", get_logger)
    monkeypatch.setattr(program, f"replay_{domain}_events", fake_replay)

    with (
        nullcontext() if failure is None else pytest.raises(failure, match="synthetic")
    ):
        program.main()

    assert steps == [
        "settings",
        ("configure", f"{domain}-replay"),
        "import",
        "settings",
        "engine",
        "factory",
        "session",
        "begin",
        "replay",
        *(
            [
                "commit",
                "close",
                ("logger", program.__name__),
                ("log", f"{domain}_events_replayed", 7),
            ]
            if failure is None
            else ["rollback", "close"]
        ),
        "dispose",
    ]
