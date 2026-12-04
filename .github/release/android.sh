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
env -u ANDROID_KEYSTORE_PASSWORD -u ANDROID_KEY_PASSWORD -u ANDROID_KEY_ALIAS \
  -u CAMPUS_ANDROID_KEYSTORE flutter build apk --release \
  --build-name "$version" --build-number "$build_number" \
  --dart-define="CAMPUS_DOMAIN=$domain" \
  --dart-define="CAMPUS_API_URL=$api" \
  --dart-define="CAMPUS_REALTIME_URL=$realtime" \
  --dart-define="CAMPUS_DOWNLOAD_URL=$download"
apk=build/app/outputs/flutter-apk/app-release.apk
apksigner=$(find "${ANDROID_HOME:?}/build-tools" -name apksigner -type f | sort -V | tail -n 1)
badging=$("${apksigner%/*}/aapt" dump badging "$apk")
grep -Fxq "sdkVersion:'26'" <<< "$badging"
mkdir -p build/release
signed=build/release/campus.apk
"$apksigner" sign --ks "${CAMPUS_ANDROID_KEYSTORE:?}" --ks-type PKCS12 \
  --ks-pass env:ANDROID_KEYSTORE_PASSWORD --key-pass env:ANDROID_KEY_PASSWORD \
  --ks-key-alias "${ANDROID_KEY_ALIAS:?}" --out "$signed" "$apk"
# Hash the certificate bytes instead of relying on the SDK's display labels.
verification=$("$apksigner" verify --min-sdk-version 26 --print-certs-pem "$signed")
if [[ $(grep -Fc -- '-----BEGIN CERTIFICATE-----' <<< "$verification") != 1 ]]; then
  echo "::error::Expected exactly one APK signer certificate"
  printf '%s\n' "$verification"
  exit 1
fi
fingerprint=$(openssl x509 -outform DER <<< "$verification" | sha256sum | cut -d ' ' -f1)
if [[ $fingerprint != "${expected_fingerprint,,}" ]]; then
  printf '::error::APK certificate fingerprint mismatch (expected %s, got %s)\n' \
    "$expected_fingerprint" "$fingerprint"
  exit 1
fi
echo "Verified the APK signer and minimum SDK 26"
