#!/usr/bin/env bash
set -euo pipefail
snapshot=$1
version=$2
build_number=$3

(
  cd "$snapshot/app"
  defines=(
    "--dart-define=CAMPUS_API_URL=${STAGE_WEB_ORIGIN:?}"
    "--dart-define=CAMPUS_REALTIME_URL=${STAGE_REALTIME_URL:?}"
    "--dart-define=CAMPUS_DOMAIN=${STAGE_DOMAIN:?}"
    "--dart-define=CAMPUS_DOWNLOAD_URL=$STAGE_WEB_ORIGIN/download"
  )
  if [[ -n ${STAGE_TELEGRAM_BOT_USERNAME:-} ]]; then
    defines+=("--dart-define=CAMPUS_TELEGRAM_BOT_USERNAME=$STAGE_TELEGRAM_BOT_USERNAME")
  fi
  if [[ -n ${STAGE_TELEGRAM_APP_NAME:-} ]]; then
    defines+=("--dart-define=CAMPUS_TELEGRAM_APP_NAME=$STAGE_TELEGRAM_APP_NAME")
  fi
  # Flutter web reads the version from pubspec.yaml when generating version.json.
  cp pubspec.yaml pubspec.yaml.original
  trap 'mv pubspec.yaml.original pubspec.yaml' EXIT
  sed -i "s/^version:.*/version: $version+$build_number/" pubspec.yaml
  flutter pub get --enforce-lockfile
  tool/build_web.sh --no-pub "${defines[@]}"
)
(
  cd "$snapshot/admin"
  npm ci
  npm run build
)
mkdir -p "$snapshot/infra/web"
mv "$snapshot/app/build/web" "$snapshot/infra/web/student"
mv "$snapshot/admin/dist" "$snapshot/infra/web/admin"
