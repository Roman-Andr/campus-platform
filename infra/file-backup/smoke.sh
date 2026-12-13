#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
umask 077

fixture=$(mktemp -d)
project="campus-files-smoke-$RANDOM"
export FILE_BACKUP_ENV="$fixture/.env" FILE_BACKUP_KEY_DIR="$fixture/keys"
export FILE_BACKUP_WORK_DIR="$fixture/work"
mkdir "$FILE_BACKUP_KEY_DIR" "$FILE_BACKUP_WORK_DIR"
export FILE_BACKUP_SMOKE_UID FILE_BACKUP_SMOKE_GID
FILE_BACKUP_SMOKE_UID=$(id -u)
FILE_BACKUP_SMOKE_GID=$(id -g)

compose() {
    docker compose --project-name "$project" -f compose.yaml -f compose.smoke.yaml "$@"
}

files() {
    compose run --rm --no-deps -T files "$@"
}

cleanup() {
    status=$?
    trap - EXIT
    docker rm -f "$project-interrupted" >/dev/null 2>&1 || true
    if (( status != 0 )); then
        compose logs --no-color --tail 50 >&2 || true
    fi
    compose down --volumes --remove-orphans || true
    rm -rf -- "$fixture"
    exit "$status"
}

secret() {
    local value
    value=$(openssl rand -hex 24)
    if [[ ${GITHUB_ACTIONS:-} == true ]]; then
        echo "::add-mask::$value" >&2
    fi
    printf '%s\n' "$value"
}

export SOURCE_ACCESS_KEY SOURCE_SECRET_KEY ARCHIVE_ACCESS_KEY ARCHIVE_SECRET_KEY PGPASSWORD
SOURCE_ACCESS_KEY=$(secret)
SOURCE_SECRET_KEY=$(secret)
ARCHIVE_ACCESS_KEY=$(secret)
ARCHIVE_SECRET_KEY=$(secret)
PGPASSWORD=$(secret)
cat > "$FILE_BACKUP_ENV" <<ENV
FILE_BACKUP_ALLOW_HTTP=1
SOURCE_ENDPOINT=http://source:9000
SOURCE_BUCKET=campus-source
SOURCE_ACCESS_KEY=$SOURCE_ACCESS_KEY
SOURCE_SECRET_KEY=$SOURCE_SECRET_KEY
ARCHIVE_ENDPOINT=http://external:9000
ARCHIVE_BUCKET=campus-archive
ARCHIVE_PREFIX=campus-drill
ARCHIVE_ACCESS_KEY=$ARCHIVE_ACCESS_KEY
ARCHIVE_SECRET_KEY=$ARCHIVE_SECRET_KEY
RESTORE_ENDPOINT=http://source:9000
RESTORE_BUCKET=campus-recovered
RESTORE_ACCESS_KEY=$SOURCE_ACCESS_KEY
RESTORE_SECRET_KEY=$SOURCE_SECRET_KEY
AGE_IDENTITY_FILE=/keys/restore.key
PGHOST=database
PGDATABASE=postgres
PGUSER=postgres
PGPASSWORD=$PGPASSWORD
PGSSLMODE=disable
ENV
trap cleanup EXIT

compose build files
# Generate a disposable identity as the same UID that reads it during restore.
compose run --rm --no-deps -T --entrypoint age-keygen files \
    > "$FILE_BACKUP_KEY_DIR/restore.key"
recipient=$(sed -n 's/^# public key: //p' "$FILE_BACKUP_KEY_DIR/restore.key")
echo "AGE_RECIPIENT=$recipient" >> "$FILE_BACKUP_ENV"
compose run --rm --no-deps -T --entrypoint age-keygen files \
    > "$FILE_BACKUP_KEY_DIR/wrong.key"

compose up -d --wait --wait-timeout 90 source external database
source_endpoint="http://$(compose port source 9000)"
archive_endpoint="http://$(compose port external 9000)"
export AWS_DEFAULT_REGION=us-east-1 AWS_EC2_METADATA_DISABLED=true AWS_PAGER=""
export AWS_REQUEST_CHECKSUM_CALCULATION=when_required AWS_RESPONSE_CHECKSUM_VALIDATION=when_required

s3() {
    local endpoint=$1 access=$2 key=$3
    shift 3
    AWS_ACCESS_KEY_ID=$access AWS_SECRET_ACCESS_KEY=$key \
        aws --endpoint-url "$endpoint" s3api "$@"
}

source_s3() { s3 "$source_endpoint" "$SOURCE_ACCESS_KEY" "$SOURCE_SECRET_KEY" "$@"; }
archive_s3() { s3 "$archive_endpoint" "$ARCHIVE_ACCESS_KEY" "$ARCHIVE_SECRET_KEY" "$@"; }
expect_failure() {
    if "$@"; then
        echo "Expected failure from $1" >&2
        exit 1
    fi
}

source_s3 create-bucket --bucket campus-source >/dev/null
source_s3 create-bucket --bucket campus-recovered >/dev/null
archive_s3 create-bucket --bucket campus-archive >/dev/null
expect_failure files check
stale_key=campus-drill/v1/20000101T000000000000Z-00000000000000000000000000000000.tar.age
echo "stale listing fixture" > "$fixture/stale.age"
archive_s3 put-object --bucket campus-archive --key "$stale_key" --body "$fixture/stale.age" >/dev/null
expect_failure files check
archive_s3 delete-object --bucket campus-archive --key "$stale_key" >/dev/null
expect_failure s3 "$archive_endpoint" "$SOURCE_ACCESS_KEY" "$SOURCE_SECRET_KEY" \
    list-objects-v2 --bucket campus-archive

# The large fixture forces multipart completion. Its key is private metadata.
photo=listing/private-drill-file/photo
preview=listing/private-drill-file/preview
document=reference/00000000-0000-0000-0000-000000000001/00000000-0000-0000-0000-000000000002/source
export_key=data-exports/drill/campus-data.json
voice=chat-voice/00000000-0000-0000-0000-000000000004/raw.pcm
head -c $((10 * 1024 * 1024)) /dev/urandom > "$fixture/original"
printf 'preview fixture\n' > "$fixture/preview"
printf 'reference fixture\n' > "$fixture/document"
printf '\001\000' > "$fixture/voice"
printf '{"export":"drill"}\n' > "$fixture/export"
source_s3 put-object --bucket campus-source --key "$photo" --body "$fixture/original" \
    --content-type image/jpeg --cache-control 'private, no-store' --metadata variant=original >/dev/null
source_s3 put-object --bucket campus-source --key "$preview" --body "$fixture/preview" \
    --content-type image/jpeg --metadata variant=preview >/dev/null
source_s3 put-object --bucket campus-source --key "$document" --body "$fixture/document" \
    --content-type application/pdf >/dev/null
source_s3 put-object --bucket campus-source --key "$export_key" --body "$fixture/export" \
    --content-type application/json >/dev/null
source_s3 put-object --bucket campus-source --key "$voice" --body "$fixture/voice" \
    --content-type application/octet-stream >/dev/null

compose exec -T database psql -X -U postgres -v ON_ERROR_STOP=1 <<SQL
CREATE TABLE file (key text, purpose text, status text, message_id uuid);
CREATE TABLE reference_document (id uuid, current_version integer, deleted boolean);
CREATE TABLE reference_upload (id uuid, document_id uuid, version integer);
INSERT INTO file VALUES ('${photo%/photo}', 'listing_photo', 'ready', NULL),
  ('$export_key', 'data_export', 'ready', NULL), ('pending/file', 'listing_photo', 'pending', NULL),
  ('$voice', 'chat_voice', 'ready', '00000000-0000-0000-0000-000000000003'),
  ('chat-voice/unlinked', 'chat_voice', 'ready', NULL),
  ('chat-voice/pending', 'chat_voice', 'pending', NULL),
  ('chat-voice/rejected', 'chat_voice', 'rejected', NULL);
INSERT INTO reference_document VALUES ('00000000-0000-0000-0000-000000000001', 1, false);
INSERT INTO reference_upload VALUES ('00000000-0000-0000-0000-000000000002',
  '00000000-0000-0000-0000-000000000001', 1);
SQL

# Stop a real write before multipart completion and check while it is paused
# and again after SIGKILL. Neither check may find a published archive.
compose run -d --no-deps --name "$project-interrupted" --entrypoint python \
    files /opt/campus-files/hold-upload.py backup >/dev/null
for ((attempt=1; attempt<=60; attempt++)); do
    if docker exec "$project-interrupted" test -f /work/campus-upload-ready; then
        break
    fi
    sleep 1
done
docker exec "$project-interrupted" test -f /work/campus-upload-ready
expect_failure files check
docker kill "$project-interrupted" >/dev/null
docker rm "$project-interrupted" >/dev/null
expect_failure files check

files backup > "$fixture/first.run" &
first=$!
files backup > "$fixture/second.run" &
second=$!
wait "$first"
wait "$second"
cat "$fixture/first.run" "$fixture/second.run"
archive_s3 list-objects-v2 --bucket campus-archive --prefix campus-drill/v1/ \
    --query 'length(Contents)' --output text | grep -x 2
archive_s3 put-object --bucket campus-archive --key "$stale_key" --body "$fixture/stale.age" >/dev/null
[[ $(files retention-plan --keep 2) == "$stale_key" ]]
[[ -z $(files retention-plan) ]]
archive_s3 delete-object --bucket campus-archive --key "$stale_key" >/dev/null
# Measure the selected recovery point after simulated source loss.
source_s3 delete-object --bucket campus-source --key "$photo" >/dev/null
freshness=$(files check)
echo "$freshness"
snapshot=$(sed -n 's/^Backup fresh: snapshot=\([^ ]*\).*/\1/p' <<< "$freshness")
key="campus-drill/v1/$snapshot"
archive_s3 get-object --bucket campus-archive --key "$key" "$fixture/encrypted.age" >/dev/null
head -n 1 "$fixture/encrypted.age" | grep -Fx 'age-encryption.org/v1'
if LC_ALL=C grep -aFq 'private-drill-file' "$fixture/encrypted.age"; then
    echo "Private object key found outside the encrypted archive" >&2
    exit 1
fi

expect_failure files verify-links
expect_failure compose run --rm --no-deps -T -e AGE_IDENTITY_FILE=/keys/wrong.key \
    files restore "$snapshot"
source_s3 list-objects-v2 --bucket campus-recovered --output json \
    | jq -e '(.Contents // []) | length == 0'

# Corrupt one completed archive on the disposable target, then restore its
# original ciphertext to verify that the valid snapshot remains usable.
head -c 1024 "$fixture/encrypted.age" > "$fixture/truncated.age"
archive_s3 put-object --bucket campus-archive --key "$key" --body "$fixture/truncated.age" >/dev/null
expect_failure files restore "$snapshot"
source_s3 list-objects-v2 --bucket campus-recovered --output json \
    | jq -e '(.Contents // []) | length == 0'
archive_s3 put-object --bucket campus-archive --key "$key" --body "$fixture/encrypted.age" >/dev/null

files restore "$snapshot"
files verify-links
expect_failure files restore "$snapshot"
source_s3 get-object --bucket campus-recovered --key "$photo" "$fixture/restored" >/dev/null
cmp "$fixture/original" "$fixture/restored"
source_s3 get-object --bucket campus-recovered --key "$preview" "$fixture/restored-preview" >/dev/null
cmp "$fixture/preview" "$fixture/restored-preview"
source_s3 head-object --bucket campus-recovered --key "$photo" \
    --query '[ContentType, CacheControl, Metadata.variant]' --output text \
    | grep -Fx $'image/jpeg\tprivate, no-store\toriginal'
source_s3 get-object --bucket campus-recovered --key "$voice" "$fixture/restored-voice" >/dev/null
cmp "$fixture/voice" "$fixture/restored-voice"
source_s3 delete-object --bucket campus-recovered --key "$voice" >/dev/null
if files verify-links > "$fixture/missing-voice" 2>&1; then
    echo "Expected a missing linked voice reference" >&2
    exit 1
fi
grep -Eq 'Restore is missing 1 of [0-9]+ database references' "$fixture/missing-voice"
echo "Encrypted RustFS recovery drill passed"
