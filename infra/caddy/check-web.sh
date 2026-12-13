#!/usr/bin/env bash
# Assert the static serving contract on the isolated HTTPS CI stand.
set -euo pipefail

student=${CAMPUS_WEB_ORIGIN:-https://localhost}
admin=${CAMPUS_ADMIN_WEB_ORIGIN:-https://admin.localhost}
realtime=${CAMPUS_REALTIME_ORIGIN:-wss://localhost}
storage=${CAMPUS_S3_ENDPOINT_URL:-https://storage.localhost}

headers() {
  curl --silent --show-error --insecure --fail --head "$@"
}

for site in "$student" "$admin"; do
  echo "Checking headers and routes at $site"
  response=$(headers --retry 5 --retry-all-errors --retry-max-time 30 -H 'Accept: text/html' "$site/deep/route")
  for security_header in content-security-policy strict-transport-security \
    x-content-type-options referrer-policy permissions-policy; do
    grep -Eiq "^${security_header}: " <<< "$response"
  done
  grep -Eiq '^cache-control: no-cache' <<< "$response"
  test "$(curl -sk -o /dev/null -w '%{http_code}' "$site/missing.js")" = 404
done

echo 'Checking Android App Links association'
assetlinks="$student/.well-known/assetlinks.json"
headers "$assetlinks" | grep -Eiq '^content-type: application/json'
curl -skf "$assetlinks" | python3 -c '
import json
import os
import sys

assert json.load(sys.stdin) == [{
    "relation": ["delegate_permission/common.handle_all_urls"],
    "target": {
        "namespace": "android_app",
        "package_name": "io.github.romanandr.campus",
        "sha256_cert_fingerprints": [os.environ["CAMPUS_ANDROID_CERT_SHA256"]],
    },
}]
'
test "$(curl -sk -o /dev/null -w '%{http_code}' "$admin/.well-known/assetlinks.json")" = 404

echo 'Checking application CSP policies'
student_csp=$(headers "$student/" | awk 'tolower($1) == "content-security-policy:"')
admin_csp=$(headers "$admin/" | awk 'tolower($1) == "content-security-policy:"')
[[ "$student_csp" == *"'wasm-unsafe-eval'"* ]]
[[ "$student_csp" == *"https://telegram.org/js/telegram-web-app.js"* ]]
[[ "$admin_csp" != *"telegram.org"* ]]
[[ "$student_csp" == *"$realtime $storage"* ]]
[[ "$student_csp" != *"'unsafe-eval'"* ]]
[[ "$admin_csp" != *"unsafe-eval"* ]]

echo 'Checking static asset cache and MIME headers'
headers "$student/flutter_bootstrap.js" | grep -Eiq '^cache-control: no-cache'
headers "$student/sqlite3.wasm" | grep -Eiq '^content-type: application/wasm'
test -f web/student/drift_worker.js
shopt -s nullglob
wasm=(web/student/main.dart.*.wasm)
js=(web/student/main.dart.*.js)
panel_assets=(web/admin/assets/*.js)
test "${#wasm[@]}" -eq 1
test "${#js[@]}" -eq 1
test "${#panel_assets[@]}" -gt 0
for asset in "${wasm[@]}" "${js[@]}"; do
  headers "$student/${asset#web/student/}" | grep -Eiq '^cache-control: .*immutable'
done
headers "$admin/${panel_assets[0]#web/admin/}" | grep -Eiq '^cache-control: .*immutable'

if [[ -f web/student/flutter_service_worker.js ]]; then
  headers "$student/flutter_service_worker.js" | grep -Eiq '^cache-control: no-cache'
fi
