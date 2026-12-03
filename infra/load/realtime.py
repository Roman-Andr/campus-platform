"""Maintain authenticated Centrifugo sockets and record peer publications."""

import json
from time import monotonic, time
from uuid import uuid4

import gevent
import websocket
from gevent.pool import Pool
from locust.contrib.fasthttp import FastHttpSession


class OnlinePeers:
    def __init__(self, client_factory, websocket_url, pairs, log):
        self.client_factory = client_factory
        self.url = websocket_url
        self.pairs = pairs
        self.log = log
        self.active = set()
        self.sockets = []
        self.workers = []
        self.pending = {}
        self.deliveries = {}
        self.errors = []

    @staticmethod
    def token(client: FastHttpSession, path, body=None):
        response = client.post(
            path,
            headers={**client.headers, "Idempotency-Key": str(uuid4())},
            json=body,
        )
        if response.status_code != 200:
            raise RuntimeError(
                f"realtime token endpoint returned {response.status_code}"
            )
        return response.json()["token"]

    @staticmethod
    def messages(connection):
        for line in connection.recv().splitlines():
            message = json.loads(line)
            if not message:
                connection.send("{}")
            else:
                yield message

    def setup(self, actor, dialog):
        client = self.client_factory(actor)
        channel = f"chat:{dialog}"
        token = self.token(client, "/realtime/connection-token")
        subscription = self.token(
            client, "/realtime/subscription-token", {"channel": channel}
        )
        connection = websocket.create_connection(
            f"{self.url}?probe_actor={actor}", timeout=8, suppress_origin=True
        )
        self.sockets.append(connection)
        commands = [
            ("connect", {"data": {"token": token}}),
            ("subscribe", {"channel": channel, "token": subscription}),
        ]
        for number, (command, data) in enumerate(commands, start=1):
            connection.send(json.dumps({"id": number, command: data}))
            while True:
                replies = list(self.messages(connection))
                reply = next(
                    (reply for reply in replies if reply.get("id") == number), None
                )
                if reply is not None:
                    if command not in reply:
                        raise RuntimeError(
                            f"realtime {command} failed, code {reply.get('error', {}).get('code')}"
                        )
                    break
        connection.settimeout(45)
        self.active.add(actor)
        self.workers.append(gevent.spawn(self.listen, actor, channel, connection))

    def start(self):
        pool = Pool(30)
        jobs = [
            pool.spawn(self.setup, actor, dialog)
            for left, right, dialog in self.pairs
            for actor in (left, right)
        ]
        gevent.joinall(jobs, raise_error=True)

    def listen(self, actor, channel, connection):
        try:
            while True:
                for reply in self.messages(connection):
                    push = reply.get("push", {})
                    if "disconnect" in push or "unsubscribe" in push:
                        raise RuntimeError("socket or subscription closed by server")
                    publication = push.get("pub", {}).get("data", {})
                    client_id = publication.get("client_id")
                    expected = self.pending.get(client_id)
                    if expected is None or push.get("channel") != channel:
                        continue
                    peer, sender, started = expected
                    if actor == peer and publication.get("sender_id") == sender:
                        if client_id in self.deliveries:
                            self.errors.append("duplicate publication to the peer")
                        else:
                            delay = monotonic() - started
                            self.deliveries[client_id] = delay
                            self.log("delivery", client_id=client_id, seconds=delay, observed=time())
        except Exception as error:  # noqa: BLE001 - retain sanitized trial evidence
            self.errors.append(f"socket reader stopped ({type(error).__name__})")
        finally:
            self.active.discard(actor)

    def close(self):
        gevent.killall(self.workers)
        for connection in self.sockets:
            connection.shutdown()
