"""Timestamp synthetic WebSocket publications at the stand boundary."""

import asyncio
import json
from time import time
from urllib.parse import parse_qs, urlsplit

from websockets.asyncio.client import connect
from websockets.asyncio.server import serve
from websockets.exceptions import ConnectionClosed


async def forward(source, destination, *, actor=None):
    try:
        async for frame in source:
            if actor is not None:
                observed = time()
                for line in frame.splitlines():
                    data = json.loads(line).get("push", {}).get("pub", {}).get("data", {})
                    if (client_id := data.get("client_id")) and data.get("sender_id") != actor:
                        print(json.dumps({"client_id": client_id, "observed": observed}), flush=True)
            await destination.send(frame)
    except ConnectionClosed:
        pass


async def relay(peer):
    actor = parse_qs(urlsplit(peer.request.path).query)["probe_actor"][0]
    async with connect("ws://127.0.0.1:18001/connection/websocket", proxy=None) as upstream:
        outgoing = asyncio.create_task(forward(peer, upstream))
        incoming = asyncio.create_task(forward(upstream, peer, actor=actor))
        _, pending = await asyncio.wait([outgoing, incoming], return_when=asyncio.FIRST_COMPLETED)
        for task in pending:
            task.cancel()
        await asyncio.gather(outgoing, incoming, return_exceptions=True)


async def main():
    async with serve(relay, "127.0.0.1", 18002) as server:
        await server.serve_forever()


asyncio.run(main())
