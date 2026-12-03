#!/usr/bin/env bash
# Run on the dedicated stand, with the same Compose file/project options.
set -euo pipefail
output=$1
shift
while true; do
  at=$(date -u +%FT%TZ)
  mapfile -t containers < <(docker compose "$@" ps -q api worker scheduler postgres redis centrifugo)
  docker stats --no-stream --format '{{json .}}' "${containers[@]}" |
    jq -c --arg at "$at" '. + {$at}' >> "$output/containers.jsonl"
  docker compose "$@" exec -T postgres sh -c '
    psql -At -U "$POSTGRES_USER" "$POSTGRES_DB" -c "
      SELECT row_to_json(t) FROM (
        SELECT clock_timestamp() AS at, numbackends, xact_commit, xact_rollback,
          blks_read, blks_hit, tup_returned, temp_bytes, deadlocks
        FROM pg_stat_database WHERE datname = current_database()
      ) t"
  ' >> "$output/postgres.jsonl"
  sleep 5
done
