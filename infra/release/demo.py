#!/usr/bin/env python3
import argparse
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import http.client
import json
import math
import os
from pathlib import Path
import re
import ssl
import threading
import time
from urllib.parse import urlencode, urlsplit
from uuid import uuid4


class Client:
    def __init__(self, origin, ca=None, token=None):
        address = urlsplit(origin)
        if address.path not in ("", "/") or address.scheme not in ("http", "https"):
            raise ValueError("Expected an HTTP(S) origin without a path")
        if address.scheme == "https":
            self.connection = http.client.HTTPSConnection(
                address.hostname,
                address.port,
                timeout=15,
                context=ssl.create_default_context(cafile=ca),
            )
        else:
            self.connection = http.client.HTTPConnection(
                address.hostname, address.port, timeout=15
            )
        self.token = token

    def request(self, method, path, data=None, *, status=200, key=None):
        headers = {
            "X-Client-Platform": "android",
            "X-Client-Version": "0.2.0",
            "Accept-Language": "ru",
        }
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"
        if method != "GET":
            headers["Idempotency-Key"] = key or str(uuid4())
        body = None
        if data is not None:
            body = json.dumps(data).encode()
            headers["Content-Type"] = "application/json"
        self.connection.request(method, path, body=body, headers=headers)
        response = self.connection.getresponse()
        payload = response.read()
        if response.status != status:
            raise RuntimeError(
                f"{method} {path}: HTTP {response.status}, expected {status}"
            )
        return json.loads(payload) if payload else None

    def close(self):
        self.connection.close()


def require(condition, message):
    if not condition:
        raise RuntimeError(message)


def write_json(path, value, *, private=False):
    destination = Path(path)
    if private:
        descriptor = open(
            destination, "x", opener=lambda name, flags: os.open(name, flags, 0o600)
        )
    else:
        descriptor = destination.open("x")
    with descriptor as output:
        json.dump(value, output, ensure_ascii=False, indent=2)
        output.write("\n")


def messages(mail, email):
    return mail.request(
        "GET", "/api/v1/search?" + urlencode({"query": f'to:"{email}"'})
    )["messages"]


def sign_in(api, mail, email, first_name, required):
    seen = {message["ID"] for message in messages(mail, email)}
    api.request("POST", "/api/v1/auth/sign-in-codes", {"email": email}, status=202)
    until = time.monotonic() + 30
    code = None
    while time.monotonic() < until:
        for message in messages(mail, email):
            if message["ID"] in seen:
                continue
            if email not in {recipient["Address"] for recipient in message["To"]}:
                continue
            full = mail.request("GET", f"/api/v1/message/{message['ID']}")
            match = re.search(r"\b[0-9]{6}\b", full["Text"])
            if match:
                code = match.group()
                break
        if code:
            break
        time.sleep(0.5)
    require(code is not None, "No new sign-in email arrived in Mailpit")
    device_id = str(uuid4())
    tokens = api.request(
        "POST",
        "/api/v1/auth/sign-in",
        {
            "email": email,
            "code": code,
            "device_id": device_id,
            "device_name": "Release API demonstration",
            "first_name": first_name,
            "last_name": "Демонстрационный",
            "accepted_document_ids": required,
        },
    )
    require(tokens["user"]["account_type"] == "student", "Expected a student account")
    require(not tokens["user"]["profile_complete"], "Demo requires a fresh account")
    api.token = tokens["access_token"]
    return {
        "access_token": api.token,
        "user_id": tokens["user"]["id"],
        "device_id": device_id,
    }


def scenario(origin, mailpit, ca):
    owner, guest, mail = Client(origin, ca), Client(origin, ca), Client(mailpit)
    try:
        require(
            owner.request("GET", "/api/v1/health")["status"] == "ok", "API is not ready"
        )
        required = [
            document["id"]
            for document in owner.request("GET", "/api/v1/documents")
            if document["required"]
        ]
        require(len(required) == 3, "Expected policy, processing consent and rules")
        run = uuid4().hex[:12]
        actors = []
        for api, role, name in ((owner, "owner", "Иван"), (guest, "guest", "Пётр")):
            actors.append(
                sign_in(api, mail, f"release-{run}-{role}@edu.hse.ru", name, required)
            )
        cities = owner.request("GET", "/api/v1/university/cities")["items"]
        city = next(city for city in cities if city["code"] == "moscow")
        faculties = owner.request(
            "GET", "/api/v1/university/faculties?" + urlencode({"city_id": city["id"]})
        )["items"]
        faculty = next(faculty for faculty in faculties if faculty["code"] == "cs")
        for api in (owner, guest):
            profile = api.request(
                "PUT",
                "/api/v1/me/profile",
                {
                    "city_id": city["id"],
                    "faculty_id": faculty["id"],
                    "dormitory_id": None,
                    "course": 2,
                },
            )
            require(profile["profile_complete"], "Profile completion failed")
        category = next(
            category
            for category in owner.request("GET", "/api/v1/listings/categories")["items"]
            if category["code"] == "other"
        )
        listing = owner.request(
            "POST",
            "/api/v1/listings/giveaways",
            {
                "category_id": category["id"],
                "title": f"Release demo desk {run}",
                "description": "Synthetic demonstration data; no real item is offered.",
                "visibility": "city",
                "audience": "students",
            },
            status=201,
        )
        listing_id = listing["id"]
        require(
            listing["status"] == "active" and listing["kind"] == "giveaway",
            "Listing was not published",
        )
        feed = guest.request("GET", "/api/v1/listings?area=city&kind=giveaway")
        require(
            any(item["id"] == listing_id for item in feed["items"]),
            "Guest cannot see the listing",
        )
        path = f"/api/v1/listings/{listing_id}/reservations"
        key = str(uuid4())
        interaction = guest.request("POST", path, status=201, key=key)
        require(interaction["status"] == "pending", "Expected a pending reservation")
        replay = guest.request("POST", path, status=201, key=key)
        require(replay == interaction, "Idempotent reservation differs")
        denied = guest.request(
            "POST",
            f"/api/v1/listings/{listing_id}/interactions/{interaction['id']}/transition",
            {"status": "accepted"},
            status=403,
        )
        require(denied["status"] == 403, "Guest must not accept their own reservation")
        accepted = owner.request(
            "POST",
            f"/api/v1/listings/{listing_id}/interactions/{interaction['id']}/transition",
            {"status": "accepted"},
        )
        require(
            accepted["status"] == "accepted" and accepted["reservation_due_at"],
            "Owner acceptance failed",
        )
        owned = owner.request("GET", f"/api/v1/listings/{listing_id}/interactions")[
            "items"
        ]
        mine = guest.request("GET", "/api/v1/listings/reservations/mine")["items"]
        for collection in (owned, mine):
            matching = [item for item in collection if item["id"] == interaction["id"]]
            require(
                len(matching) == 1 and matching[0]["status"] == "accepted",
                "Reservation differs between participants",
            )
        require(
            guest.request("GET", f"/api/v1/listings/{listing_id}")["status"] == "busy",
            "Expected a busy listing",
        )
        result = {
            "at": datetime.now(timezone.utc).isoformat(),
            "release_candidate": "v0.2.0",
            "scope": "HTTP API through Caddy; not an Android UI or physical-device test",
            "listing_id": listing_id,
            "interaction_id": interaction["id"],
            "checks": [
                "health",
                "two_email_code_sign_ins_via_worker_and_mailpit",
                "required_consents",
                "two_first_login_profiles",
                "giveaway_publication",
                "guest_feed",
                "pending_reservation",
                "idempotent_replay",
                "guest_accept_forbidden",
                "owner_acceptance",
                "both_participants_see_one_accepted_reservation",
                "listing_busy",
            ],
        }
        return result, {
            "actors": actors,
            "listing_id": listing_id,
            "interaction_id": interaction["id"],
        }
    finally:
        for client in (owner, guest, mail):
            client.close()


def load(origin, ca, sessions, duration, readers, interval):
    start = time.monotonic()
    barrier = threading.Barrier(readers)
    paths = (
        "/api/v1/listings?area=city&kind=giveaway",
        f"/api/v1/listings/{sessions['listing_id']}",
        "/api/v1/me",
    )

    def reader(index):
        client = Client(origin, ca, sessions["actors"][index % 2]["access_token"])
        samples = []
        barrier.wait()
        began = time.monotonic()
        try:
            for number in range(math.ceil(duration / interval)):
                deadline = began + number * interval
                time.sleep(max(0, deadline - time.monotonic()))
                path = paths[number % len(paths)]
                at = time.monotonic()
                if number and at >= began + duration:
                    break
                client.request("GET", path)
                samples.append(
                    {
                        "reader": index,
                        "path": path,
                        "offset_seconds": round(at - start, 6),
                        "elapsed_ms": round((time.monotonic() - at) * 1000, 3),
                        "status": 200,
                    }
                )
        finally:
            client.close()
        return samples

    with ThreadPoolExecutor(max_workers=readers) as pool:
        samples = [
            sample for batch in pool.map(reader, range(readers)) for sample in batch
        ]
    return {
        "duration_seconds": duration,
        "elapsed_seconds": round(time.monotonic() - start, 6),
        "readers": readers,
        "interval_seconds_per_reader": interval,
        "target_requests_per_second": readers / interval,
        "requests": len(samples),
        "samples": sorted(samples, key=lambda sample: sample["offset_seconds"]),
    }


def main():
    parser = argparse.ArgumentParser(
        description="Exercise the slice-0 demo over the real HTTP API"
    )
    parser.add_argument("--origin", default="https://localhost:18511")
    parser.add_argument("--mailpit", default="http://127.0.0.1:18512")
    parser.add_argument(
        "--ca", default=str(Path(__file__).resolve().parent / "tmp/root.crt")
    )
    parser.add_argument("--output", required=True)
    parser.add_argument("--sessions", required=True)
    parser.add_argument("--load-seconds", type=float)
    parser.add_argument("--readers", type=int, default=2)
    parser.add_argument("--interval", type=float, default=0.5)
    args = parser.parse_args()
    if args.load_seconds is not None:
        if args.load_seconds <= 0 or args.readers < 1 or args.interval <= 0:
            parser.error("Load duration, readers and interval must be positive")
        report = load(
            args.origin,
            args.ca,
            json.loads(Path(args.sessions).read_text()),
            args.load_seconds,
            args.readers,
            args.interval,
        )
    else:
        report, sessions = scenario(args.origin, args.mailpit, args.ca)
        write_json(args.sessions, sessions, private=True)
    write_json(args.output, report)
    print(
        json.dumps(
            {key: value for key, value in report.items() if key != "samples"},
            ensure_ascii=False,
        )
    )


if __name__ == "__main__":
    main()
