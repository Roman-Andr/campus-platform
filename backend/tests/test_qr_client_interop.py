"""Run the Flutter platform signers against the real QR API in CI."""

import asyncio
import json
import os
import socket
from pathlib import Path

import pytest
import uvicorn
from fastapi import FastAPI, Request, Response
from fastapi.middleware.cors import CORSMiddleware

from tests.test_listings import auth, borrower, owner, places
from tests.test_profile import Account
from tests.test_qr import KEY_URL, TIME_URL, accepted, scan, user_id

__all__ = ["auth", "borrower", "owner", "places"]

APP_DIR = Path(__file__).resolve().parents[2] / "app"


@pytest.mark.skipif(
    not os.getenv("QR_CLIENT_INTEROP"), reason="requires Flutter and Chrome"
)
@pytest.mark.parametrize("platform", ["tester", "chrome"])
async def test_platform_signature_reaches_qr_api(
    owner: Account, borrower: Account, platform: str
) -> None:
    listing, interaction = await accepted(owner, borrower)
    claims = {
        "listing_id": listing["id"],
        "interaction_id": interaction["id"],
        "presenter_id": str(user_id(owner)),
        "scanner_id": str(user_id(borrower)),
    }

    # Expose just the test accounts' endpoints on loopback. The Dart test
    # never needs either account's credentials or any signing material.
    bridge = FastAPI()
    bridge.add_middleware(
        CORSMiddleware,
        allow_origin_regex=r"http://(localhost|127\.0\.0\.1):\d+",
        allow_methods=["GET", "PUT", "POST"],
        allow_headers=["Content-Type", "Idempotency-Key"],
    )

    @bridge.put(KEY_URL)
    async def register(request: Request) -> Response:
        reply = await owner.auth.client.put(
            KEY_URL,
            json=await request.json(),
            headers={
                **owner.headers,
                "Idempotency-Key": request.headers["Idempotency-Key"],
            },
        )
        return Response(reply.content, reply.status_code, media_type="application/json")

    @bridge.get(TIME_URL)
    async def server_time() -> Response:
        reply = await owner.auth.client.get(TIME_URL)
        return Response(reply.content, reply.status_code, media_type="application/json")

    @bridge.post(
        f"/api/v1/listings/{listing['id']}/interactions/{interaction['id']}/qr"
    )
    async def submit(request: Request) -> Response:
        reply = await scan(borrower, listing, interaction, await request.json())
        return Response(reply.content, reply.status_code, media_type="application/json")

    runner = uvicorn.Server(uvicorn.Config(bridge, log_level="warning"))
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
        server = asyncio.create_task(runner.serve(sockets=[listener]))
        try:
            process = await asyncio.create_subprocess_exec(
                "flutter",
                "test",
                "--no-pub",
                "--reporter=expanded",
                f"--platform={platform}",
                f"--dart-define=QR_TEST_SERVER=http://127.0.0.1:{port}",
                f"--dart-define=QR_TEST_CLAIMS={json.dumps(claims)}",
                "test/features/qr/qr_signer_server_test.dart",
                cwd=APP_DIR,
                stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.STDOUT,
            )
            try:
                stdout, _ = await asyncio.wait_for(process.communicate(), timeout=240)
                assert process.returncode == 0, stdout.decode(errors="replace")
            finally:
                if process.returncode is None:
                    process.kill()
                    await process.wait()
        finally:
            runner.should_exit = True
            await server
