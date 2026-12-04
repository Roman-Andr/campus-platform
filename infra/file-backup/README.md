# RustFS file backups

Production setup is pending. Provision an external private S3 bucket off
both the application host and the edge VPS, with at least 50 GB of backup
capacity for the pilot across file and PostgreSQL backups. Allow space for
multiple full file snapshots and WAL-G retention. The CI endpoint is a
disposable RustFS instance.

## Configure

Use a separate bucket for files and a dedicated prefix per deployment.
Supply TLS endpoints and the exact bucket names. Save settings and
credentials in a private environment file outside the checkout (mode
`0600`), using [the template](.env.example). Keep WAL-G credentials and
key custody separate. Use the same operating model as WAL-G: client-side
encryption, purpose-scoped credentials and an offline recovery key.

- Source identity: `s3:ListBucket` and `s3:GetObject` on the working bucket.
- Archive writer: `s3:ListBucket` limited to `ARCHIVE_PREFIX/v1/`,
  `s3:PutObject` and `s3:AbortMultipartUpload` on objects in that prefix.
  The backup/check container has no archive deletion grant. The
  application identity has no access to the archive bucket.
- Recovery identity: `s3:ListBucket` and `s3:GetObject` for the archive
  prefix, plus `s3:ListBucket`, `s3:GetObject`, `s3:PutObject` and
  `s3:AbortMultipartUpload` for the dedicated recovery bucket. Keep
  deletion credentials in a separate operator account.

On an operator machine, set `umask 077` and run
`age-keygen -o campus-files.key`, then `age-keygen -y campus-files.key` to
obtain the public `AGE_RECIPIENT`. Put only the recipient in the backup
configuration. Store the identity in the project secrets vault with an
offline escrow copy. During recovery the coordinator retrieves the
identity for the selected generation from that vault and mounts it into
the recovery container. Record the recipient and its activation date in
the vault. Keep older identities until the corresponding archives have
been retired. The tools are Python 3.14, boto3 1.44.3, and the Debian
trixie packages for age and the PostgreSQL client.

Set the following exports in the operator shell. For scheduling, put the
same assignments without `export` in
`~/.config/campus-file-backup/compose.env`.

```sh
export FILE_BACKUP_COMPOSE=/path/to/infra/file-backup/compose.yaml
export FILE_BACKUP_ENV=/private/config/file-backup.env
export FILE_BACKUP_KEY_DIR=/private/empty-key-dir
export FILE_BACKUP_WORK_DIR=/private/backup-scratch
docker compose -f "$FILE_BACKUP_COMPOSE" build files
docker compose -f "$FILE_BACKUP_COMPOSE" run --rm -T files backup
docker compose -f "$FILE_BACKUP_COMPOSE" run --rm -T files check
```

Keep the scratch directory private on encrypted storage and writable by
container UID/GID 10001. Reserve at least one full bucket's worth of
scratch space. During recovery that directory holds the decrypted tar
until cleanup. If a container is forcibly stopped, remove its abandoned
scratch directory after checking that no run still owns it. For a
scheduled writer, mount an empty key directory. Use only one scheduler
per source and prefix. Independent concurrent runs still have distinct
keys and publish independently.

Install the three files from `systemd/` in
`~/.config/systemd/user/`, then run:

```sh
systemctl --user daemon-reload
systemctl --user enable --now campus-files-backup.timer campus-files-check.timer
systemctl --user list-timers 'campus-files-*'
journalctl --user -u campus-files@backup.service -u campus-files@check.service
```

The backup runs at 00:20 and 12:20 UTC to leave time for recovery from
an unsuccessful run within the 24-hour file RPO. Enable user lingering
if the operator has no persistent login. Monitor both units for a
nonzero exit and monitor the latest successful freshness check from
outside the backup host so a stopped timer or offline host is visible.
`check` reports the current age since the start of the newest completed
snapshot and fails for missing, future-dated, or more than 24-hour-old
snapshots. After a failed backup, inspect the journal, address the
cause and rerun `systemctl --user start campus-files@backup.service`.
The production monitoring route is configured when the bucket is
provisioned.

## Publication and retention

The snapshot contains all listed object bodies, SHA-256 checksums and
S3 user metadata and content headers. Keys and metadata stay inside
the encrypted archive. S3 generates new ETags and timestamps on
restore. Each read is conditional on the listed ETag and the bucket
inventory must agree before and after capture. A changing inventory
fails the run. On a busy source, retry during a quiet window. This is
an inventory check across S3 requests. A precise cross-store recovery
point requires quiescing file writes and coordinating with WAL-G.

The writer finishes encryption before uploading a uniquely named
archive. S3 publishes the archive as a single object when the upload
completes. Killed or failed uploads leave earlier snapshots available.
Enable a lifecycle rule to abort incomplete multipart uploads after
one day. Source deletion has no effect on existing archives.

Retain the newest seven completed snapshots and every completed
snapshot less than seven days old. Use the read-only plan after a restore
drill and review the keys before deleting the eligible objects with the
separate retention account. Use one retention operator at a time. Keep
the latest confirmed good snapshot if a newer recovery drill fails.
Apply no age-only expiration to completed objects, since an outage
could otherwise delete the last recoverable copy.

```sh
docker compose -f "$FILE_BACKUP_COMPOSE" run --rm -T files retention-plan
# With the operator's AWS CLI profile and each individually approved key:
aws --profile campus-file-retention --endpoint-url "$ARCHIVE_ENDPOINT" \
  s3api delete-object --bucket "$ARCHIVE_BUCKET" --key "$APPROVED_KEY"
```

If the provider uses bucket versioning, retire eligible object versions
under the same retention policy. Keep the restore identity for any
version still retained. Use the retention window for protected backup
storage and reapply current file expiry and deletion workflows before
putting recovered data into service.

## Restore and verify

1. Create a private, empty bucket with an isolated name and credentials.
   Prepare a separate recovery env file from the template. Supply the
   original `SOURCE_BUCKET` name, archive read credentials, restore
   settings and `AGE_IDENTITY_FILE` under `/keys`. Point
   `FILE_BACKUP_KEY_DIR` to the private directory that holds the
   escrowed identity. Grant container UID/GID 10001 read access.
2. On an isolated PostgreSQL instance, restore the application's
   database with WAL-G at the selected snapshot time. Provide `PGHOST`,
   `PGDATABASE`, `PGUSER` and `PGPASSWORD` for that isolated database.
   The verifier's database role needs SELECT access to `file`,
   `reference_document` and `reference_upload`.
3. Select the snapshot reported by the backup or freshness check.
   Record the simulated loss time minus the capture start encoded in
   the name, in UTC. The newest recoverable snapshot must give an RPO
   of at most 24 hours. Run the following with the recovery env file.
   Both commands must succeed before using the recovered bucket.

```sh
export FILE_BACKUP_ENV=/private/config/file-recovery.env
export FILE_BACKUP_KEY_DIR=/private/escrow-key-dir
docker compose -f "$FILE_BACKUP_COMPOSE" run --rm -T files restore "$SNAPSHOT"
docker compose -f "$FILE_BACKUP_COMPOSE" run --rm -T files verify-links
```

Restore authenticates the archive, validates every member against its
manifest before writing, and reads each restored object back to
verify its checksum and metadata. The SQL check covers ready original
and preview photo variants, ready data export objects, and the source
of each current reference document. Pending upload links are
transient. A missing DB reference means the chosen database and
file recovery points require reconciliation. If restore stops during
writes, use a new empty bucket for the next attempt.

The reproducible drill is `infra/file-backup/smoke.sh` from the
repository root. It uses Docker Compose, AWS CLI, jq and OpenSSL, with
disposable RustFS endpoints, a PostgreSQL reference fixture, and
ephemeral credentials. It exits nonzero on a failed check. The final
full-service recovery exercise is tracked separately in #163.
