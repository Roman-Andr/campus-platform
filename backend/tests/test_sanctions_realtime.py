"""The Centrifugo connection proxy revokes live and cached WebSocket access."""

import asyncio
import json
import socket
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from typing import Any

import cent
import httpx2
import pytest
import uvicorn
from pydantic import SecretStr
from testcontainers.core.container import DockerContainer
from websockets.asyncio.client import ClientConnection, connect
from websockets.exceptions import ConnectionClosed

from campus.modules.realtime import personal_channel
from tests.services import CENTRIFUGO_API_KEY, CENTRIFUGO_IMAGE
from tests.test_identity import CENTRIFUGO_SECRET
from tests.test_moderation_admin import call
from tests.test_profile import Account
from tests.test_sanctions import auth, block_account, moderator, owner, places, uid

__all__ = ["auth", "moderator", "owner", "places"]


@asynccontextmanager
async def serve_proxy(account: Account) -> AsyncIterator[int]:
    """Expose the real ASGI proxy to a container on the host test network."""
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        server = uvicorn.Server(
            uvicorn.Config(account.auth.app, lifespan="off", log_level="warning")
        )
        task = asyncio.create_task(server.serve(sockets=[listener]))
        try:
            async with asyncio.timeout(10):
                while not server.started:
                    if task.done():
                        await task
                    await asyncio.sleep(0.02)
            yield listener.getsockname()[1]
        finally:
            server.should_exit = True
            await task


async def start_connection(
    websocket: ClientConnection, credentials: dict[str, Any]
) -> dict[str, Any]:
    await websocket.send(json.dumps({"id": 1, "connect": credentials}))
    return dict(json.loads(await asyncio.wait_for(websocket.recv(), 5)))


async def wait_for_centrifugo(url: str) -> None:
    async with httpx2.AsyncClient() as client, asyncio.timeout(15):
        while True:
            try:
                if (await client.get(url + "/health")).status_code == 200:
                    return
            except httpx2.ConnectError:
                pass
            await asyncio.sleep(0.1)


async def test_socket_disconnect_and_reconnect_rejection(
    owner: Account,
    moderator: Account,
    unused_tcp_port: int,
) -> None:
    port = unused_tcp_port
    base = f"http://127.0.0.1:{port}"
    websocket_url = f"ws://127.0.0.1:{port}/connection/websocket"
    settings = owner.auth.settings.model_copy(
        update={
            "centrifugo_token_hmac_secret": SecretStr(CENTRIFUGO_SECRET),
            "centrifugo_api_url": base + "/api",
            "centrifugo_api_key": SecretStr(CENTRIFUGO_API_KEY),
        }
    )
    owner.auth.app.state.settings = settings
    async with serve_proxy(owner) as api_port:
        container = (
            DockerContainer(CENTRIFUGO_IMAGE)
            .with_kwargs(network_mode="host")
            .with_env("CENTRIFUGO_HTTP_SERVER_PORT", str(port))
            .with_env("CENTRIFUGO_HEALTH_ENABLED", "true")
            .with_env("CENTRIFUGO_HTTP_API_KEY", CENTRIFUGO_API_KEY)
            .with_env("CENTRIFUGO_CLIENT_PROXY_CONNECT_ENABLED", "true")
            .with_env(
                "CENTRIFUGO_CLIENT_PROXY_CONNECT_ENDPOINT",
                f"http://127.0.0.1:{api_port}/_internal/realtime/connect",
            )
            .with_env("CENTRIFUGO_CLIENT_SUBSCRIPTION_TOKEN_ENABLED", "true")
            .with_env(
                "CENTRIFUGO_CLIENT_SUBSCRIPTION_TOKEN_HMAC_SECRET_KEY",
                CENTRIFUGO_SECRET,
            )
            .with_env(
                "CENTRIFUGO_CHANNEL_WITHOUT_NAMESPACE_ALLOW_USER_LIMITED_CHANNELS",
                "true",
            )
        )
        with container:
            await wait_for_centrifugo(base)
            connection = await call(owner, "POST", "/realtime/connection-token")
            channel = personal_channel(uid(owner)).name
            subscription = await call(
                owner, "POST", "/realtime/subscription-token", {"channel": channel}
            )
            assert connection.status_code == subscription.status_code == 200
            credential = {"data": {"token": connection.json()["token"]}}
            async with connect(websocket_url) as websocket:
                connected = await start_connection(websocket, credential)
                assert "connect" in connected, connected
                await websocket.send(
                    json.dumps(
                        {
                            "id": 2,
                            "subscribe": {
                                "channel": channel,
                                "token": subscription.json()["token"],
                            },
                        }
                    )
                )
                subscribed = json.loads(await asyncio.wait_for(websocket.recv(), 5))
                assert "subscribe" in subscribed, subscribed
                async with cent.AsyncClient(
                    base + "/api", api_key=CENTRIFUGO_API_KEY
                ) as server:
                    await server.publish(channel=channel, data={"before": True})
                    before = json.loads(await asyncio.wait_for(websocket.recv(), 5))
                    assert before["push"]["pub"]["data"] == {"before": True}
                    await block_account(moderator, owner)
                    await server.publish(channel=channel, data={"after": True})
                    try:
                        final = json.loads(await asyncio.wait_for(websocket.recv(), 5))
                        assert "disconnect" in final["push"], final
                    except ConnectionClosed:
                        pass
            async with connect(websocket_url) as websocket:
                denied = await start_connection(websocket, credential)
                assert denied["error"]["code"] == 103, denied
            async with connect(websocket_url) as websocket:
                with pytest.raises(ConnectionClosed):
                    await start_connection(
                        websocket, {"token": subscription.json()["token"]}
                    )
