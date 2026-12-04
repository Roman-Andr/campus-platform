#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../app"

version=$1
expected_fingerprint=$2
[[ $version =~ ^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$ ]]
build_number=$(( BASH_REMATCH[1] * 1000000 + BASH_REMATCH[2] * 1000 + BASH_REMATCH[3] ))
(( build_number > 0 ))

domain=${CAMPUS_DOMAIN:-campus.romanandr.ru}
api=${CAMPUS_API_URL:-https://$domain}
realtime=${CAMPUS_REALTIME_URL:-wss://$domain/connection/websocket}
download=${CAMPUS_DOWNLOAD_URL:-https://$domain/download}
# The build regenerates native plugin registration in release mode.
flutter build apk --release \
  --build-name "$version" --build-number "$build_number" \
  --dart-define="CAMPUS_DOMAIN=$domain" \
  --dart-define="CAMPUS_API_URL=$api" \
  --dart-define="CAMPUS_REALTIME_URL=$realtime" \
  --dart-define="CAMPUS_DOWNLOAD_URL=$download"
apk=build/app/outputs/flutter-apk/app-release.apk
apksigner=$(find "${ANDROID_HOME:?}/build-tools" -name apksigner -type f | sort -V | tail -n 1)
badging=$("${apksigner%/*}/aapt" dump badging "$apk")
grep -Fxq "sdkVersion:'26'" <<< "$badging"
fingerprint=$("$apksigner" verify --min-sdk-version 26 --print-certs "$apk" |
  awk -F ': ' '/^Signer #1 certificate SHA-256 digest:/ {print $2}')
if [[ $fingerprint != "$expected_fingerprint" ]]; then
  echo "::error::APK certificate does not match the expected signing certificate"
  exit 1
fi
mkdir -p build/release
cp "$apk" build/release/campus.apk
