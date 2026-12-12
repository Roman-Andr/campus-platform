"""Cleanup guarantees of shared authenticated API test resources."""

from unittest.mock import patch

import pytest
from pydantic import SecretStr
from sqlalchemy.ext.asyncio import AsyncEngine, AsyncSession

from campus.core.config import Settings
from campus.modules.identity import seed_documents
from tests import web_app


class FixtureError(Exception):
    pass


@pytest.mark.parametrize("during_seed", [True, False], ids=["seed", "consumer"])
async def test_account_test_session_disposes_engine_after_failure(
    database_url: str, redis_url: str, during_seed: bool
) -> None:
    async def fail_after_seed(db: AsyncSession) -> None:
        await seed_documents(db)
        raise FixtureError("seed failed")

    with (
        pytest.MonkeyPatch.context() as monkeypatch,
        patch.object(
            AsyncEngine, "dispose", autospec=True, side_effect=AsyncEngine.dispose
        ) as dispose,
    ):
        if during_seed:
            monkeypatch.setattr(web_app, "seed_documents", fail_after_seed)
        with pytest.raises(
            FixtureError, match="seed failed" if during_seed else "consumer failed"
        ):
            async with web_app.account_test_session(
                Settings(database_url=SecretStr(database_url)), redis_url
            ):
                raise FixtureError("consumer failed")
        dispose.assert_awaited_once()
