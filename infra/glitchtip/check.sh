#!/usr/bin/env bash
# Uses an isolated Compose project and ephemeral credentials on a CI runner.
set -euo pipefail
cd "$(dirname "$0")/.."

scratch=$(mktemp -d)
chmod 700 "$scratch"
env_file="$scratch/.env"
cp .env.example "$env_file"
cat >> "$env_file" <<EOF
GLITCHTIP_DB_PASSWORD=$(openssl rand -hex 32)
GLITCHTIP_SECRET_KEY=$(openssl rand -hex 32)
CAMPUS_ENVIRONMENT=test
CAMPUS_RELEASE=campus-reporting-check
CADDY_HTTP_PORT=127.0.0.1:18080
CADDY_HTTPS_PORT=127.0.0.1:18443
CAMPUS_WEB_ROOT=$scratch/web
EOF
mkdir -p "$scratch/web/student" "$scratch/web/admin"
project="campus-reporting-$(openssl rand -hex 4)"
compose() {
    docker compose --env-file "$env_file" -f compose.yaml -p "$project" --profile glitchtip "$@"
}

cleanup() {
    result=$?
    trap - EXIT
    if (( result != 0 )); then
        compose ps -a || true
        compose logs --no-color --tail 60 caddy api glitchtip glitchtip-db || true
    fi
    compose down --volumes || result=1
    rm -rf "$scratch"
    exit "$result"
}
trap cleanup EXIT

compose up --build --wait --wait-timeout 240 caddy glitchtip
compose cp glitchtip/probe-collector.py glitchtip:/tmp/probe-collector.py
collector() {
    compose exec -T -e PROBE_ACTION="$1" glitchtip python manage.py shell         --interface python -c 'exec(open("/tmp/probe-collector.py").read())'
}
dsn=$(collector setup | tail -n 1)
key_and_project=${dsn#https://}
key=${key_and_project%%@*}
project_id=${dsn##*/}
[[ "$key" =~ ^[0-9a-f]{32}$ && "$project_id" =~ ^[1-9][0-9]*$ ]]
if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
    echo "::add-mask::$key"
fi
internal_dsn="http://$key@glitchtip:8000/$project_id"

compose cp caddy:/data/caddy/pki/authorities/local/root.crt "$scratch/root.crt"
public() {
    curl --silent --show-error --max-time 10 --noproxy '*'         --cacert "$scratch/root.crt" --resolve errors.localhost:18443:127.0.0.1 "$@"
}
origin=https://errors.localhost:18443
for path in / /_health/ /api/0/organizations/ "/api/$project_id/envelope/"; do
    [[ $(public -o /dev/null -w '%{http_code}' "$origin$path") == 404 ]]
done
curl --fail --silent --show-error --max-time 10 http://127.0.0.1:18826/_health/ > /dev/null
cat <<EOF | public --fail --header 'Content-Type: application/x-sentry-envelope'     --header "X-Sentry-Auth: Sentry sentry_version=7, sentry_key=$key"     --data-binary @- "$origin/api/$project_id/envelope/" > /dev/null
{"event_id":"86c5c08c4bc448a8a71deaeab97ed696"}
{"type":"event"}
{"event_id":"86c5c08c4bc448a8a71deaeab97ed696","platform":"other","message":"Public TLS ingest check"}
EOF

backend() {
    timeout 35s docker compose --env-file "$env_file" -f compose.yaml -p "$project"         exec -T -e CAMPUS_SENTRY_DSN="$internal_dsn" api python - "$1" < glitchtip/probe-backend.py
}
for process in api worker scheduler; do
    backend "$process"
done
collector verify

app_revision() {
    compose exec -T postgres sh -c         'psql -v ON_ERROR_STOP=1 -At -U "$POSTGRES_USER" "$POSTGRES_DB" -c "SELECT version_num FROM alembic_version"'
}
campus_stream() {
    compose exec -T redis sh -c         'REDISCLI_AUTH="$REDIS_PASSWORD" redis-cli -n 0 XLEN campus:tasks'
}
revision=$(app_revision)
queued=$(campus_stream)
[[ -n "$revision" && "$queued" =~ ^[1-9][0-9]*$ ]]
collector retention
[[ $(app_revision) == "$revision" && $(campus_stream) == "$queued" ]]

compose stop glitchtip
backend api
backend worker
compose run --rm --no-deps glitchtip-db
compose up --no-deps --force-recreate --wait --wait-timeout 150 glitchtip
compose cp glitchtip/probe-collector.py glitchtip:/tmp/probe-collector.py
collector restart
docker stats --no-stream --format '{{.Name}} {{.MemUsage}}' "$(compose ps -q glitchtip)"
echo "GlitchTip checks passed."
