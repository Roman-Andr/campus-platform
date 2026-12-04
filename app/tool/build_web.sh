#!/usr/bin/env bash
# Build the Caddy artifact in CI after resolving the locked Flutter dependencies.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

flutter build web --wasm --web-content-hash --no-web-resources-cdn "$@"

# Match pubspec.lock. Drift's prebuilt worker ships in the locked Dart package.
sqlite_version=3.9.1
sqlite_sha256=e7451780e78c56ff864fe9317a0fbcd6aeb2e8de3beba7f5efd963202f7ec3d9
curl --fail --silent --show-error --location --retry 3 \
  "https://github.com/simolus3/sqlite3.dart/releases/download/sqlite3-${sqlite_version}/sqlite3.wasm" \
  --output build/web/sqlite3.wasm
echo "${sqlite_sha256}  build/web/sqlite3.wasm" | sha256sum --check
python3 - <<'PY'
import json
import shutil
from pathlib import Path
from urllib.parse import urljoin
from urllib.request import url2pathname

config = Path(".dart_tool/package_config.json").resolve()
packages = json.loads(config.read_text())["packages"]
drift = next(package for package in packages if package["name"] == "drift")
root = Path(url2pathname(urljoin(config.as_uri(), drift["rootUri"])[len("file:"):]))
shutil.copyfile(root / "drift_worker.js", "build/web/drift_worker.js")
PY
