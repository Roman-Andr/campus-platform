#!/usr/bin/env bash
set -euo pipefail
destination=${1:?Pass the download directory}
scripts=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
repository=${STAGE_RELEASE_REPOSITORY:-Roman-Andr/campus-platform}
data=$(mktemp)
trap 'rm -f "$data"' EXIT
status=$(curl --silent --show-error --output "$data" --write-out '%{http_code}' \
  --max-time 15 "https://api.github.com/repos/$repository/releases/latest")
case "$status" in
  200) python3 "$scripts/render-download.py" "$repository" "$data" "$destination" ;;
  404) [[ -f "$destination/index.html" ]] ||
    python3 "$scripts/render-download.py" "$repository" /dev/null "$destination" ;;
  *) echo "GitHub Releases returned HTTP $status" >&2; exit 1 ;;
esac
