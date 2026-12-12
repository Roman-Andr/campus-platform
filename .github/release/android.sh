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
# One APK per ABI: a universal APK carries the engine, the Dart snapshot and
# the native dependencies of every architecture at once (~106 MB). The two
# published ABIs cover phones; x86_64 is only used by the emulator and is not
# released. Obfuscation with split debug info saves another ~2.5 MiB of the
# Dart snapshot; the symbols are archived for symbolication of crash reports.
#
# The build regenerates native plugin registration in release mode.
env -u ANDROID_KEYSTORE_PASSWORD -u ANDROID_KEY_PASSWORD -u ANDROID_KEY_ALIAS \
  -u CAMPUS_ANDROID_KEYSTORE flutter build apk --release \
  --target-platform android-arm,android-arm64 \
  --split-per-abi \
  --obfuscate \
  --split-debug-info=build/symbols \
  --build-name "$version" --build-number "$build_number" \
  --dart-define="CAMPUS_DOMAIN=$domain" \
  --dart-define="CAMPUS_API_URL=$api" \
  --dart-define="CAMPUS_REALTIME_URL=$realtime" \
  --dart-define="CAMPUS_DOWNLOAD_URL=$download"

apksigner=$(find "${ANDROID_HOME:?}/build-tools" -name apksigner -type f | sort -V | tail -n 1)
aapt="${apksigner%/*}/aapt"
mkdir -p build/release

# Validates one split APK and signs it with the release key.
#   $1 — built APK, $2 — signed output, $3 — expected ABI,
#   $4 — expected versionCode (Flutter adds 1000 * ABI_VERSION to the build
#   number: 1000 for armeabi-v7a, 2000 for arm64-v8a).
sign_apk() {
  local source=$1 target=$2 abi=$3 expected_version_code=$4
  local badging version_code entries stray verification fingerprint
  badging=$("$aapt" dump badging "$source")
  grep -Fxq "sdkVersion:'26'" <<< "$badging"
  version_code=$(grep -o "versionCode='[0-9]*'" <<< "$badging" | head -n 1 | tr -dc '0-9')
  if [[ $version_code != "$expected_version_code" ]]; then
    printf '::error::%s has versionCode %s, expected %s\n' \
      "$source" "$version_code" "$expected_version_code"
    exit 1
  fi
  # Android libraries are published as AARs with the native code of every ABI
  # (ML Kit ships ~9 MiB of foreign-ABI libraries), and only ABI splits strip
  # it. Catch a build that silently carries foreign code again.
  entries=$(unzip -Z1 "$source")
  stray=$(grep '^lib/' <<< "$entries" | grep -v "^lib/$abi/" || true)
  if [[ -n $stray ]]; then
    printf '::error::%s contains native code for another ABI:\n%s\n' "$source" "$stray"
    exit 1
  fi
  # A fresh install must be able to scan before any Play Services download.
  if ! grep -Fxq "lib/$abi/libbarhopper_v3.so" <<< "$entries" ||
     ! grep -Eq '^assets/.*barcode.*\.tflite$' <<< "$entries"; then
    echo "::error::$source is missing the bundled barcode scanner for $abi"
    exit 1
  fi
  grep -E '^assets/.*barcode.*\.tflite$' <<< "$entries"
  "$apksigner" sign --ks "${CAMPUS_ANDROID_KEYSTORE:?}" --ks-type PKCS12 \
    --ks-pass env:ANDROID_KEYSTORE_PASSWORD --key-pass env:ANDROID_KEY_PASSWORD \
    --ks-key-alias "${ANDROID_KEY_ALIAS:?}" --out "$target" "$source"
  # Hash the certificate bytes instead of relying on the SDK's display labels.
  verification=$("$apksigner" verify --min-sdk-version 26 --print-certs-pem "$target")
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
  echo "Verified $target ($abi, versionCode $version_code, minimum SDK 26)"
}

sign_apk build/app/outputs/flutter-apk/app-arm64-v8a-release.apk \
  build/release/campus.apk arm64-v8a $(( build_number + 2000 ))
sign_apk build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk \
  build/release/campus-v7a.apk armeabi-v7a $(( build_number + 1000 ))

# Symbols are needed to read obfuscated stack traces: `flutter symbolize` or
# the Sentry upload use the files archived here.
for arch in android-arm android-arm64; do
  if [[ ! -s build/symbols/app.$arch.symbols ]]; then
    echo "::error::Missing debug symbols for $arch"
    exit 1
  fi
done
tar -czf build/release/campus-symbols.tar.gz -C build \
  symbols/app.android-arm.symbols symbols/app.android-arm64.symbols

printf 'Release artifacts:\n'
ls -l build/release
