"""Opt-in Android acceptance of group purchase shares over the real API.

CAMPUS_RUN_PURCHASE_CLIENT=1 CAMPUS_PURCHASE_TEST_DEVICE_SERIAL=emulator-5554 \
    uv run pytest tests/test_purchase_client.py -s
Requires Docker, a dedicated Android test emulator and Flutter/adb on PATH.
"""

import asyncio
import json
import os
from datetime import timedelta
from pathlib import Path
from urllib.parse import urlsplit

import pytest
import uvicorn

from campus.core import clock
from campus.core.storage import Storage
from tests.test_identity import DEVICE, Auth
from tests.test_listing_purchase import deadlines, instant, join, publish_purchase
from tests.test_listings import borrower, owner, request
from tests.test_photos import at, rustfs, storage
from tests.test_profile import Account, auth, places

__all__ = ["auth", "borrower", "owner", "places", "rustfs", "storage"]
RUN_CLIENT = os.environ.get("CAMPUS_RUN_PURCHASE_CLIENT") == "1"
DEVICE_SERIAL = os.environ.get("CAMPUS_PURCHASE_TEST_DEVICE_SERIAL", "")
APP = Path(__file__).resolve().parents[2] / "app"
PORT = 18043


async def adb_reverse(port: int) -> None:
    process = await asyncio.create_subprocess_exec(
        "adb", "-s", DEVICE_SERIAL, "reverse", f"tcp:{port}", f"tcp:{port}"
    )
    assert await process.wait() == 0


@pytest.mark.skipif(not RUN_CLIENT, reason="opt-in Android acceptance")
async def test_two_user_purchase_client(
    auth: Auth,
    owner: Account,
    borrower: Account,
    storage: Storage,
    tmp_path: Path,
) -> None:
    assert DEVICE_SERIAL.startswith("emulator-"), (
        "Select a dedicated Android test emulator"
    )
    deadline = clock.now() + timedelta(hours=2)
    listing = await publish_purchase(
        owner, title="Integration pickup", collection_deadline=instant(deadline)
    )
    joined = await join(borrower, listing, 2)
    assert joined.status_code == 201
    share_id = joined.json()["id"]
    with at(deadline + timedelta(seconds=1)):
        assert await deadlines(owner) == 1
    fixed = await request(owner, "GET", f"/{listing['id']}")
    assert fixed.json()["purchase_stage"] == "fixed"

    defines = tmp_path / "client.json"
    defines.write_text(
        json.dumps(
            {
                "CAMPUS_API_URL": f"http://127.0.0.1:{PORT}",
                "CAMPUS_TEST_OWNER_REFRESH": owner.tokens["refresh_token"],
                "CAMPUS_TEST_PARTICIPANT_REFRESH": borrower.tokens["refresh_token"],
                "CAMPUS_TEST_DEVICE": DEVICE,
                "CAMPUS_TEST_PURCHASE_LISTING": listing["id"],
                "CAMPUS_TEST_PURCHASE_SHARE": share_id,
            }
        )
    )
    # Signed storage links keep the host and port, so Android reaches the
    # same RustFS address through adb reverse.
    storage_port = urlsplit(storage.settings.s3_endpoint_url or "").port
    assert storage_port is not None
    # The fixture owns the lifespan; Uvicorn only exposes it to Android.
    server = uvicorn.Server(
        uvicorn.Config(
            auth.app,
            host="127.0.0.1",
            port=PORT,
            lifespan="off",
            log_level="warning",
        )
    )
    serving = asyncio.create_task(server.serve())
    try:
        while not server.started:
            if serving.done():
                await serving
            await asyncio.sleep(0.05)
        await adb_reverse(PORT)
        await adb_reverse(storage_port)
        process = await asyncio.create_subprocess_exec(
            "flutter",
            "test",
            "integration_test/purchase_test.dart",
            "-d",
            DEVICE_SERIAL,
            "--concurrency=1",
            f"--dart-define-from-file={defines}",
            cwd=APP,
            env={
                **os.environ,
                "GRADLE_OPTS": (
                    "-Dorg.gradle.jvmargs=-Xmx1536m -Dorg.gradle.workers.max=2"
                ),
            },
        )
        try:
            assert await asyncio.wait_for(process.wait(), timeout=900) == 0
            incoming = await request(owner, "GET", f"/{listing['id']}/interactions")
            assert incoming.status_code == 200
            [share] = incoming.json()["items"]
            assert share["id"] == share_id
            assert share["status"] == "completed"
            assert share["completion_method"] == "qr"
        finally:
            if process.returncode is None:
                process.terminate()
                await process.wait()
    finally:
        server.should_exit = True
        await serving
