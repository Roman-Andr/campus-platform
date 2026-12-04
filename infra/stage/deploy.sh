#!/usr/bin/env bash
set -euo pipefail
umask 077

scripts=$(dirname "$(realpath "${BASH_SOURCE[0]}")")
root=${CAMPUS_STAGE_ROOT:?Set CAMPUS_STAGE_ROOT}
[[ $root == /* && -d $root ]]
cd "$root"
mkdir -p releases download
exec 9>deploy.lock
flock 9

compose() {
  "$scripts/compose.sh" "$@"
}

check_health() {
  curl --fail --silent --show-error --retry 5 --retry-all-errors --max-time 10 \
    "${STAGE_WEB_ORIGIN:?}/api/v1/health" | jq -e '.status == "ok"' >/dev/null
}

point_source() {
  ln -sfn "$1" .source-next && mv -Tf .source-next source
}

notify_failure() {
  local message=$1
  echo "$message" >&2
  if [[ -n ${STAGE_ALERT_BOT_TOKEN:-} && -n ${STAGE_ALERT_CHAT_ID:-} ]]; then
    # Pass the token via stdin and omit curl diagnostics containing the URL.
    printf 'url = "https://api.telegram.org/bot%s/sendMessage"\n' "$STAGE_ALERT_BOT_TOKEN" |
      curl --config - --silent --fail --max-time 15 --output /dev/null \
        --data-urlencode "chat_id=$STAGE_ALERT_CHAT_ID" \
        --data-urlencode "text=$message" ||
      echo "Could not send the deployment alert" >&2
  fi
}

recover() {
  local old candidate
  old=$(cat pending/old) && candidate=$(cat pending/candidate) || return
  echo "Recovering after an interrupted or failed deployment of $candidate" >&2
  if [[ -f pending/database.dump ]]; then
    compose "$candidate" stop caddy api worker scheduler || return
    compose "$old" up -d --wait --wait-timeout 180 postgres || return
    # The dump includes the database definition. Recreate it so objects
    # introduced by failed migrations are removed too.
    compose "$old" exec -T postgres sh -ec '
      pg_restore --exit-on-error --clean --if-exists --create -U "$POSTGRES_USER" -d postgres
    ' < pending/database.dump || return
  fi
  if [[ -n $old ]]; then
    compose "$old" up --build --wait --wait-timeout 240 || return
    check_health || return
    point_source "$old" || return
  else
    compose "$candidate" stop caddy api worker scheduler || return
  fi
  mv -T pending ".recovered-${candidate##*/}" &&
    rm -r ".recovered-${candidate##*/}"
}

on_exit() {
  local status=$?
  trap - EXIT INT TERM
  if (( status == 0 )); then return; fi
  if [[ -d pending ]]; then
    if recover; then
      notify_failure "Campus deployment of ${tag:-unknown} failed. Recovery completed."
    else
      notify_failure "Campus deployment of ${tag:-unknown} failed. Recovery is pending."
    fi
  else
    notify_failure "Campus deployment of ${tag:-unknown} failed."
  fi
  if [[ -n ${staging:-} ]]; then rm -rf -- "$staging"; fi
  if [[ -n ${checkpoint:-} && -d $checkpoint ]]; then rm -r -- "$checkpoint"; fi
  exit "$status"
}

if [[ -d pending ]]; then
  if ! recover; then
    notify_failure "Campus deployment recovery is pending."
    exit 1
  fi
  notify_failure "Campus recovered an interrupted deployment."
fi

case "${1:-}" in
  --start)
    if [[ -d source ]]; then compose source up --build --wait --wait-timeout 240; fi
    exit
    ;;
  --stop)
    if [[ -d source ]]; then compose source stop; fi
    exit
    ;;
esac

if ! "$scripts/update-download.sh" "$root/download"; then
  echo "Could not refresh /download. The previous page is still available." >&2
fi

if [[ -e source && ! -L source ]]; then
  echo "Move the existing source directory into releases and replace it with a symlink." >&2
  exit 1
fi

trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ ! -d repository.git ]]; then git init --bare repository.git; fi
remote=${STAGE_GIT_URL:-https://github.com/Roman-Andr/campus-platform.git}
git --git-dir=repository.git fetch --no-tags --prune "$remote" \
  '+refs/heads/main:refs/heads/main' '+refs/tags/v*:refs/tags/v*'
tags=$(git --git-dir=repository.git tag --merged main --sort=-version:refname)
tag=${1:-$(awk '/^v(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$/ && $0 != "v0.0.0" && !found { print; found=1 }' <<< "$tags")}
if [[ -z $tag ]]; then exit 0; fi
[[ $tag =~ ^v(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$ && $tag != v0.0.0 ]]
build_number=$(( BASH_REMATCH[1] * 1000000 + BASH_REMATCH[2] * 1000 + BASH_REMATCH[3] ))
git --git-dir=repository.git merge-base --is-ancestor "refs/tags/$tag" main
commit=$(git --git-dir=repository.git rev-parse "refs/tags/$tag^{commit}")
old=$(readlink -f source || true)
if [[ ! -d $old ]]; then old=; fi
if [[ -n $old && -f $old/SOURCE_TAG && -f $old/SOURCE_COMMIT &&
  $(<"$old/SOURCE_TAG") == "$tag" && $(<"$old/SOURCE_COMMIT") == "$commit" ]]; then
  exit 0
fi
if [[ $# == 0 && -f attempted && $(<attempted) == "$tag $commit" ]]; then
  exit 0
fi

printf '%s %s\n' "$tag" "$commit" > attempted
staging=$(mktemp -d "$root/releases/.build.XXXXXXXX")
git --git-dir=repository.git archive "$commit" | tar -x -C "$staging"
install -m 600 config/.env "$staging/infra/.env"
install -m 600 config/compose.stage.yaml "$staging/infra/compose.stage.yaml"
install -m 600 config/Caddyfile "$staging/infra/caddy/Caddyfile"
printf '%s\n' "$commit" > "$staging/SOURCE_COMMIT"
printf '%s\n' "$tag" > "$staging/SOURCE_TAG"
"$scripts/build-web.sh" "$staging" "${tag#v}" "$build_number"
mv "$staging" "$staging-$tag"
candidate="$staging-$tag"
staging=
compose "$candidate" config --quiet
compose "$candidate" build

checkpoint=$(mktemp -d "$root/.checkpoint.XXXXXXXX")
printf '%s\n' "$old" > "$checkpoint/old"
printf '%s\n' "$candidate" > "$checkpoint/candidate"
mv -T "$checkpoint" pending
if [[ -n $old ]]; then
  compose "$old" up -d --wait --wait-timeout 180 postgres
  compose "$old" stop caddy api worker scheduler
  compose "$old" exec -T postgres sh -ec '
    pg_dump --format=custom -U "$POSTGRES_USER" -d "$POSTGRES_DB"
  ' > pending/database.partial
  mv pending/database.partial pending/database.dump
fi
# Publish the checkpoint before changing the schema. Keep it through signals
# and unexpected shutdowns until the new stack is known to be healthy.
compose "$candidate" up -d --wait --wait-timeout 180 postgres
compose "$candidate" run --rm --no-deps -T migrate
compose "$candidate" run --rm --no-deps -T migrate campus-seed
compose "$candidate" up --build --wait --wait-timeout 240
check_health
point_source "$candidate"
# Move the checkpoint away atomically so partial cleanup cannot trigger a restore.
mv -T pending ".verified-${candidate##*/}"
rm -r ".verified-${candidate##*/}"
rm -f attempted
echo "Deployed $tag ($commit)"
