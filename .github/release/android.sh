#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../app"

version=$1
expected_fingerprint=$2
[[ $version =~ ^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$ ]]
build_number=$(( BASH_REMATCH[1] * 1000000 + BASH_REMATCH[2] * 1000 + BASH_REMATCH[3] ))
(( build_number > 0 ))

flutter build apk --release --no-pub \
  --build-name "$version" --build-number "$build_number"
apk=build/app/outputs/flutter-apk/app-release.apk
apksigner=$(find "${ANDROID_HOME:?}/build-tools" -name apksigner -type f | sort -V | tail -n 1)
fingerprint=$("$apksigner" verify --min-sdk-version 26 --print-certs "$apk" |
  awk -F ': ' '/^Signer #1 certificate SHA-256 digest:/ {print $2}')
if [[ $fingerprint != "$expected_fingerprint" ]]; then
  echo "::error::APK certificate does not match the expected signing certificate"
  exit 1
fi
mkdir -p build/release
cp "$apk" build/release/campus.apk
