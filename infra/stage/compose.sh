#!/usr/bin/env bash
set -euo pipefail
snapshot=$(realpath -e "${1:?Pass a snapshot directory}")
shift
if [[ -s "$snapshot/SOURCE_COMMIT" ]]; then
  STAGE_IMAGE_VERSION=$(<"$snapshot/SOURCE_COMMIT")
else
  STAGE_IMAGE_VERSION=bootstrap
fi
export CAMPUS_BACKEND_IMAGE="localhost/campus-stage-backend:$STAGE_IMAGE_VERSION"
export CAMPUS_WEB_ROOT="$snapshot/infra/web"
export CAMPUS_DOWNLOAD_ROOT="${CAMPUS_STAGE_ROOT:?}/download"

exec docker compose --project-name campus-stage \
  --env-file "$snapshot/infra/.env" \
  -f "$snapshot/infra/compose.yaml" -f "$snapshot/infra/compose.stage.yaml" "$@"
