"""Back up and verify independent, encrypted RustFS snapshots."""

import argparse
import csv
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
from contextlib import closing
from datetime import UTC, datetime, timedelta
from pathlib import Path
from uuid import uuid4

import boto3
from boto3.s3.transfer import TransferConfig
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

TIMESTAMP = "%Y%m%dT%H%M%S%fZ"
SNAPSHOT = re.compile(r"(\d{8}T\d{12}Z)-[a-f0-9]{32}\.tar\.age")
HEADERS = (
    "CacheControl",
    "ContentDisposition",
    "ContentEncoding",
    "ContentLanguage",
    "ContentType",
    "Expires",
    "Metadata",
)
TRANSFER = TransferConfig(
    multipart_threshold=8 * 1024**2,
    multipart_chunksize=64 * 1024**2,
    max_concurrency=2,
)
CHUNK = 1024**2


def required(name):
    value = os.environ.get(name)
    if not value:
        raise ValueError(f"Set {name}")
    return value


class Bucket:
    def __init__(self, role):
        self.name = required(f"{role}_BUCKET")
        self.endpoint = required(f"{role}_ENDPOINT").rstrip("/")
        if not self.endpoint.startswith("https://") and not (
            os.environ.get("FILE_BACKUP_ALLOW_HTTP") == "1"
            and self.endpoint.startswith("http://")
        ):
            raise ValueError(f"{role}_ENDPOINT must use HTTPS")
        self.s3 = boto3.client(
            "s3",
            endpoint_url=self.endpoint,
            region_name=os.environ.get(f"{role}_REGION", "us-east-1"),
            aws_access_key_id=required(f"{role}_ACCESS_KEY"),
            aws_secret_access_key=required(f"{role}_SECRET_KEY"),
            config=Config(
                signature_version="s3v4",
                s3={"addressing_style": "path"},
                request_checksum_calculation="when_required",
                response_checksum_validation="when_required",
                connect_timeout=5,
                read_timeout=60,
                retries={"mode": "standard", "total_max_attempts": 3},
            ),
        )

    def list(self, prefix=""):
        pages = self.s3.get_paginator("list_objects_v2")
        for page in pages.paginate(Bucket=self.name, Prefix=prefix):
            yield from page.get("Contents", ())

    def read(self, key, **conditions):
        return self.s3.get_object(Bucket=self.name, Key=key, **conditions)

    def inventory(self):
        return {
            item["Key"]: (item["ETag"], item["Size"], item["LastModified"])
            for item in self.list()
        }


def archive_prefix():
    prefix = required("ARCHIVE_PREFIX").strip("/")
    if not re.fullmatch(r"[\w.-]+(?:/[\w.-]+)*", prefix, re.ASCII):
        raise ValueError("Use a dedicated ARCHIVE_PREFIX with path segments")
    return f"{prefix}/v1/"


def archive_entries(remote):
    prefix = archive_prefix()
    snapshots = []
    for item in remote.list(prefix):
        name = item["Key"].removeprefix(prefix)
        match = SNAPSHOT.fullmatch(name)
        if match and item["Size"] > 0:
            snapshots.append(
                (datetime.strptime(match[1], TIMESTAMP).replace(tzinfo=UTC), name)
            )
    return sorted(snapshots, reverse=True)


def headers(response):
    result = {name: response[name] for name in HEADERS if name in response}
    if "Expires" in result:
        result["Expires"] = result["Expires"].isoformat()
    return result


class HashReader:
    def __init__(self, stream):
        self.stream = stream
        self.digest = hashlib.sha256()

    def read(self, size):
        data = self.stream.read(size)
        self.digest.update(data)
        return data


def write_snapshot(source, output, name):
    before = source.inventory()
    manifest = {"snapshot": name, "source_bucket": source.name, "objects": []}
    with tarfile.open(fileobj=output, mode="w|") as archive:
        for index, (key, (etag, size, _modified)) in enumerate(sorted(before.items())):
            response = source.read(key, IfMatch=etag)
            with closing(response["Body"]) as stream:
                if (response["ETag"], response["ContentLength"]) != (etag, size):
                    raise ValueError("Source object changed during capture")
                reader = HashReader(stream)
                member = tarfile.TarInfo(f"objects/{index}")
                member.size = size
                archive.addfile(member, reader)
                manifest["objects"].append(
                    {
                        "key": key,
                        "size": size,
                        "sha256": reader.digest.hexdigest(),
                        "headers": headers(response),
                    }
                )
        if before != source.inventory():
            raise ValueError(
                "Source inventory changed during capture. Retry the backup"
            )
        payload = json.dumps(manifest, separators=(",", ":")).encode()
        member = tarfile.TarInfo("manifest.json")
        member.size = len(payload)
        archive.addfile(member, io.BytesIO(payload))
    return len(before)


def backup():
    recipient = required("AGE_RECIPIENT")
    source, remote = Bucket("SOURCE"), Bucket("ARCHIVE")
    if source.name == remote.name:
        raise ValueError("Use a separate archive bucket name")
    start = datetime.now(UTC)
    name = f"{start.strftime(TIMESTAMP)}-{uuid4().hex}.tar.age"
    key = archive_prefix() + name
    with tempfile.TemporaryDirectory() as directory:
        ciphertext = Path(directory) / "snapshot.age"
        with (
            ciphertext.open("wb") as output,
            subprocess.Popen(
                ["/usr/bin/age", "-r", recipient],
                stdin=subprocess.PIPE,
                stdout=output,
                stderr=subprocess.DEVNULL,
            ) as encryption,
        ):
            count = write_snapshot(source, encryption.stdin, name)
            encryption.stdin.close()
            if encryption.wait():
                raise ValueError("age encryption failed. Check AGE_RECIPIENT")
        remote.s3.upload_file(str(ciphertext), remote.name, key, Config=TRANSFER)
    elapsed = (datetime.now(UTC) - start).total_seconds()
    print(
        f"Backup complete: snapshot={name} objects={count} "
        f"elapsed_seconds={elapsed:.1f}"
    )


def check():
    snapshots = archive_entries(Bucket("ARCHIVE"))
    if not snapshots:
        raise ValueError("No completed file backup")
    start, name = snapshots[0]
    age = (datetime.now(UTC) - start).total_seconds()
    if not 0 <= age <= timedelta(hours=24).total_seconds():
        raise ValueError(
            f"Invalid recovery point age: snapshot={name} age_seconds={age:.1f}"
        )
    print(f"Backup fresh: snapshot={name} recovery_point_age_seconds={age:.1f}")


def retention_plan(keep, min_age_days):
    if keep < 1 or min_age_days < 1:
        raise ValueError("Retention must protect at least one snapshot and one day")
    cutoff = datetime.now(UTC) - timedelta(days=min_age_days)
    prefix = archive_prefix()
    for start, name in archive_entries(Bucket("ARCHIVE"))[keep:]:
        if start < cutoff:
            print(prefix + name)


def validate_archive(archive, name, source_name):
    members = archive.getmembers()
    if not members or members[-1].name != "manifest.json" or not members[-1].isfile():
        raise ValueError("Snapshot manifest is missing")
    manifest = json.load(archive.extractfile(members[-1]))
    if manifest["snapshot"] != name or manifest["source_bucket"] != source_name:
        raise ValueError("Snapshot does not match the selected name and source bucket")
    objects = manifest["objects"]
    keys = {entry["key"] for entry in objects}
    if len(keys) != len(objects) or len(members) != len(objects) + 1:
        raise ValueError("Snapshot object list does not match its manifest")
    for index, entry in enumerate(objects):
        member = members[index]
        if (
            member.name != f"objects/{index}"
            or not member.isfile()
            or member.size != entry["size"]
        ):
            raise ValueError("Invalid snapshot member")
        with archive.extractfile(member) as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != entry["sha256"]:
                raise ValueError("Snapshot member checksum mismatch")
    return list(zip(members[:-1], objects, strict=True))


def restore(name):
    if not SNAPSHOT.fullmatch(name):
        raise ValueError(
            "Select a snapshot name reported by the backup or check command"
        )
    identity = required("AGE_IDENTITY_FILE")
    source_name = required("SOURCE_BUCKET")
    remote, target = Bucket("ARCHIVE"), Bucket("RESTORE")
    if target.name in (source_name, remote.name):
        raise ValueError("Use a separate restore bucket name")
    if next(target.list(), None) is not None:
        raise ValueError("Restore bucket must be empty")
    with tempfile.TemporaryDirectory() as directory:
        plaintext = Path(directory) / "snapshot.tar"
        # Authenticate the entire archive before opening it or writing any objects.
        response = remote.read(archive_prefix() + name)
        with (
            closing(response["Body"]) as stream,
            plaintext.open("wb") as output,
            subprocess.Popen(
                ["/usr/bin/age", "-d", "-i", identity],
                stdin=subprocess.PIPE,
                stdout=output,
                stderr=subprocess.DEVNULL,
            ) as decryption,
        ):
            try:
                shutil.copyfileobj(stream, decryption.stdin, CHUNK)
                decryption.stdin.close()
            except BrokenPipeError as error:
                raise ValueError(
                    "age could not decrypt the snapshot with this identity"
                ) from error
            if decryption.wait():
                raise ValueError(
                    "age authentication failed. Check the snapshot and identity"
                )
        with tarfile.open(plaintext, "r:") as archive:
            entries = validate_archive(archive, name, source_name)
            for member, entry in entries:
                properties = entry["headers"].copy()
                if "Expires" in properties:
                    properties["Expires"] = datetime.fromisoformat(
                        properties["Expires"]
                    )
                with archive.extractfile(member) as stream:
                    target.s3.upload_fileobj(
                        stream,
                        target.name,
                        entry["key"],
                        ExtraArgs=properties,
                        Config=TRANSFER,
                    )
                result = target.read(entry["key"])
                with closing(result["Body"]) as restored:
                    digest = hashlib.file_digest(restored, "sha256").hexdigest()
                if (
                    digest != entry["sha256"]
                    or result["ContentLength"] != entry["size"]
                    or headers(result) != entry["headers"]
                ):
                    raise ValueError("Restored checksum or S3 metadata mismatch")
    print(f"Restore complete: snapshot={name} objects={len(entries)}")


def verify_links():
    required("PGHOST")
    required("PGDATABASE")
    target = Bucket("RESTORE")
    if target.name in (required("SOURCE_BUCKET"), required("ARCHIVE_BUCKET")):
        raise ValueError("Verify against an isolated restore bucket")
    query = Path(__file__).with_name("references.sql").read_text()
    result = subprocess.run(
        ["/usr/bin/psql", "-Xwq", "--csv", "--tuples-only", "--set=ON_ERROR_STOP=1"],
        input=query,
        text=True,
        stdout=subprocess.PIPE,
        check=True,
    )
    expected = {row[0] for row in csv.reader(io.StringIO(result.stdout))}
    missing = expected.difference(item["Key"] for item in target.list())
    if missing:
        raise ValueError(
            f"Restore is missing {len(missing)} of {len(expected)} database references"
        )
    print(f"Database references verified: objects={len(expected)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for command in ("backup", "check", "verify-links"):
        commands.add_parser(command)
    commands.add_parser("restore").add_argument("snapshot")
    retention = commands.add_parser("retention-plan")
    retention.add_argument("--keep", type=int, default=7)
    retention.add_argument("--min-age-days", type=int, default=7)
    args = parser.parse_args()
    try:
        match args.command:
            case "backup":
                backup()
            case "check":
                check()
            case "restore":
                restore(args.snapshot)
            case "retention-plan":
                retention_plan(args.keep, args.min_age_days)
            case "verify-links":
                verify_links()
    except ClientError as error:
        print(
            f"File backup error: S3 {error.operation_name} failed "
            f"({error.response['Error']['Code']})",
            file=sys.stderr,
        )
        return 1
    except (
        BotoCoreError,
        OSError,
        subprocess.SubprocessError,
        tarfile.TarError,
    ) as error:
        print(f"File backup error: {type(error).__name__}", file=sys.stderr)
        return 1
    except ValueError as error:
        print(f"File backup error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
