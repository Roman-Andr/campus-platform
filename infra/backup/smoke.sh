#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."

project="campus-walg-$$-$RANDOM"
private=$(mktemp -d)
chmod 700 "$private"
export RUSTFS_ACCESS_KEY="walg-$(openssl rand -hex 8)"
export RUSTFS_SECRET_KEY
RUSTFS_SECRET_KEY=$(openssl rand -hex 24)
key=$(openssl rand -hex 32)
wrong_key=$(openssl rand -hex 32)
if [[ ${GITHUB_ACTIONS:-} == true ]]; then
    printf '::add-mask::%s\n' "$RUSTFS_ACCESS_KEY" "$RUSTFS_SECRET_KEY" "$key" "$wrong_key"
fi
export AWS_ACCESS_KEY_ID="$RUSTFS_ACCESS_KEY" AWS_SECRET_ACCESS_KEY="$RUSTFS_SECRET_KEY"
export AWS_REGION=us-east-1 AWS_EC2_METADATA_DISABLED=true AWS_MAX_ATTEMPTS=2
export CAMPUS_BACKUP_ENV_FILE="$private/walg.env"
export CAMPUS_RESTORE_ENV_FILE="$CAMPUS_BACKUP_ENV_FILE"
export CAMPUS_BACKUP_ARCHIVE_TIMEOUT=5s CAMPUS_BACKUP_ARCHIVE_DEADLINE=8s
export CAMPUS_BACKUP_PROBE_WAIT_SECONDS=35 CAMPUS_BACKUP_RETAIN_FULL=2
export CAMPUS_SMOKE_S3_NETWORK="${project}_data"
export POSTGRES_USER=walg_smoke POSTGRES_DB=walg_smoke
unset COMPOSE_FILE
bucket=campus-pg-drill
prefix=pg18/drill
cat > "$CAMPUS_BACKUP_ENV_FILE" <<CONFIG
WALG_S3_PREFIX=s3://$bucket/$prefix
AWS_REGION=$AWS_REGION
AWS_ENDPOINT=http://rustfs:9000
AWS_S3_FORCE_PATH_STYLE=true
AWS_ACCESS_KEY_ID=$AWS_ACCESS_KEY_ID
AWS_SECRET_ACCESS_KEY=$AWS_SECRET_ACCESS_KEY
WALG_LIBSODIUM_KEY=$key
CAMPUS_BACKUP_ALLOW_HTTP=true
CONFIG

source_db() {
    docker compose -p "$project" --env-file .env.example -f compose.yaml \
        -f compose.backup.yaml -f backup/compose.smoke.yaml "$@"
}

restore_db() {
    docker compose -p "$project-restore" --env-file .env.example \
        -f backup/compose.restore.yaml -f backup/compose.restore-smoke.yaml "$@"
}

cleanup() {
    local result=$?
    if (( result != 0 )); then
        source_db logs --no-color --tail 120 postgres rustfs >&2 || true
        restore_db logs --no-color --tail 120 restore >&2 || true
    fi
    restore_db down --volumes >/dev/null || true
    source_db down --timeout 10 --volumes >/dev/null || true
    rm -rf "$private"
}
trap cleanup EXIT

on_source() { source_db exec -T --user postgres postgres "$@"; }
sql() { on_source psql -XAtq -v ON_ERROR_STOP=1 -d "$POSTGRES_DB" -U "$POSTGRES_USER" "$@"; }
s3() {
    local endpoint
    endpoint=$(source_db port rustfs 9000)
    aws --no-cli-pager --endpoint-url "http://$endpoint" s3api "$@"
}
assert() {
    if [[ $1 != "$2" ]]; then
        printf '%s (expected %s, got %s)\n' "$3" "$2" "$1" >&2
        exit 1
    fi
}
expect_failure() {
    if "$@"; then
        printf 'Unexpected success for %s\n' "$1" >&2
        exit 1
    fi
}
backup_names() { on_source wal-g backup-list --json | jq -r '.[].backup_name' | sort; }
reject_restore() {
    local diagnostic
    # The fixture errors are permanent. Skip WAL-G's download retry backoff.
    if diagnostic=$(restore_db run --rm -T -e WALG_DOWNLOAD_CONCURRENCY=1 \
        -e WALG_DOWNLOAD_FILE_RETRIES=0 restore 2>&1); then
        printf 'Restore unexpectedly accepted an unreadable backup\n' >&2
        exit 1
    fi
    printf '%s\n' "$diagnostic"
    [[ $diagnostic == *'failed to extract files'* ]]
}

source_db build postgres
source_db up -d --wait --wait-timeout 90 rustfs
s3 create-bucket --bucket "$bucket"
source_db up -d --wait --wait-timeout 90 postgres
on_source postgres --version
on_source wal-g --version
expect_failure on_source env WALG_LIBSODIUM_KEY= campus-walg backup
expect_failure on_source env WALG_S3_PREFIX= campus-walg backup
expect_failure on_source env WALG_S3_PREFIX="s3://missing-bucket/$prefix" \
    AWS_MAX_ATTEMPTS=1 timeout 20 wal-g backup-list

sql -c "CREATE EXTENSION vector" -c "CREATE TABLE recovery_probe (id integer PRIMARY KEY)"
sql -c "INSERT INTO recovery_probe VALUES (1)"
sql -c "CREATE DATABASE glitchtip"
on_source psql -XAtq -v ON_ERROR_STOP=1 -d glitchtip -U "$POSTGRES_USER" \
    -c "CREATE TABLE recovery_probe AS SELECT 'glitchtip-ok' AS marker"
on_source campus-walg check

on_source campus-walg backup
first=$(backup_names)
assert "$(printf '%s\n' "$first" | wc -l | tr -d ' ')" 1 'First backup count'
on_source campus-walg backup
second=$(backup_names | tail -n 1)
[[ -n $second && $second != "$first" ]]

# Hold the same volume lock in a different exec process without a timing race.
on_source bash -c 'exec 9<"$PGDATA"
    flock 9
    set +e
    campus-walg backup
    status=$?
    test "$status" -eq 75'

marker_epoch=$(date +%s)
sql -c "INSERT INTO recovery_probe VALUES (2)"
target=$(sql -c "SELECT to_char(clock_timestamp() AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"')")
sql -c "INSERT INTO recovery_probe VALUES (3)"
on_source campus-walg check
archive_delay=$(( $(date +%s) - marker_epoch ))
(( archive_delay <= 900 ))

on_source campus-walg backup
retained=$(backup_names)
mapfile -t kept <<< "$retained"
assert "${#kept[@]}" 2 'Retention backup count'
assert "${kept[0]}" "$second" 'Oldest retained backup'
failure_epoch=$(date +%s)
rpo=$((failure_epoch - marker_epoch))
(( rpo <= 900 ))

# Stop S3 and prove an active probe reports the stalled archive.
source_db stop rustfs
expect_failure on_source campus-walg check
source_db stop --timeout 10 postgres
source_db up -d --wait --wait-timeout 90 rustfs

export CAMPUS_RESTORE_BACKUP="$second" CAMPUS_RESTORE_TARGET="$target"
restore_start=$(date +%s)
restore_db up -d --no-build --wait --wait-timeout 120 restore
restore_seconds=$(( $(date +%s) - restore_start ))
restored_sql() {
    restore_db exec -T --user postgres restore psql -XAtq -v ON_ERROR_STOP=1 \
        -U "$POSTGRES_USER" "$@"
}
assert "$(restored_sql -d "$POSTGRES_DB" -c 'SELECT string_agg(id::text, chr(44) ORDER BY id) FROM recovery_probe')" \
    '1,2' 'Campus recovery boundary'
assert "$(restored_sql -d glitchtip -c 'SELECT marker FROM recovery_probe')" \
    glitchtip-ok 'GlitchTip database'
restore_db down --volumes
report=$(printf 'RustFS drill: WAL archive delay %ss, marker-to-loss RPO %ss, isolated restore %ss.' \
    "$archive_delay" "$rpo" "$restore_seconds")
printf '%s\n' "$report"

# A different encryption key must fail during backup-fetch.
sed "s/^WALG_LIBSODIUM_KEY=.*/WALG_LIBSODIUM_KEY=$wrong_key/" \
    "$CAMPUS_BACKUP_ENV_FILE" > "$private/wrong-key.env"
CAMPUS_RESTORE_ENV_FILE="$private/wrong-key.env" reject_restore
restore_db down --volumes

# Damage a data object of the selected base and require another failed fetch.
object=$(s3 list-objects-v2 --bucket "$bucket" \
    --prefix "$prefix/basebackups_005/$second/tar_partitions/" \
    --query 'Contents[0].Key' --output text)
[[ $object == "$prefix/basebackups_005/$second/tar_partitions/"* ]]
printf 'damaged archive object\n' > "$private/corrupt"
s3 put-object --bucket "$bucket" --key "$object" --body "$private/corrupt"
reject_restore

if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    printf '%s\n' "$report" >> "$GITHUB_STEP_SUMMARY"
fi
