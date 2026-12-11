#!/usr/bin/env bash
# Run on the dedicated stand, with the same Compose file/project options.
set -euo pipefail
output=$1
shift
while true; do
  at=$(date -u +%FT%TZ)
  services='["api","worker","scheduler","postgres","redis","centrifugo"]'
  inventory=$(docker compose "$@" ps --format json api worker scheduler postgres redis centrifugo)
  inventory=$(jq -ces --argjson services "$services" '
    flatten | select((map(.Service) | unique | sort) == ($services | sort))
  ' <<< "$inventory")
  mapfile -t containers <<< "$(jq -r '.[].ID' <<< "$inventory")"
  names=$(jq -c 'map({key: .Name, value: .Service}) | from_entries' <<< "$inventory")
  docker stats --no-stream --format '{{json .}}' "${containers[@]}" |
    jq -ce --arg at "$at" --argjson names "$names" '
      . + {
        $at, service: $names[.Name], CPUPerc: (.CPUPerc // .CPU),
        BlockIO: (.BlockIO // {read_bytes: .BlockInput, write_bytes: .BlockOutput}),
        NetIO: (.NetIO // {rx_bytes: .NetInput, tx_bytes: .NetOutput})
      }
      | select(.service != null and .CPUPerc != null and .MemUsage != null)
      | select(.BlockIO | type == "string" or (.read_bytes != null and .write_bytes != null))
      | select(.NetIO | type == "string" or (.rx_bytes != null and .tx_bytes != null))
    ' >> "$output/containers.jsonl"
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
