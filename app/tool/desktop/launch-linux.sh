#!/bin/sh
set -eu

bundle=$(dirname "$(readlink -f "$0")")
if ldd "$bundle/campus" | grep -q 'libsecret-1\.so.*not found'; then
  message='Campus requires libsecret (libsecret-1-0 on Ubuntu) and an unlocked desktop keyring.'
  printf '%s\n' "$message" >&2
  if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && command -v zenity >/dev/null; then
    zenity --error --text="$message"
  fi
  exit 1
fi
exec "$bundle/campus" "$@"
