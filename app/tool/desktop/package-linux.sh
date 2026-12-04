#!/usr/bin/env bash
set -euo pipefail

output="$PWD/build/desktop-packages"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$output"
root="$stage/package"
bundle="$root/usr/lib/$APP_NAME"
mkdir -p "$bundle" "$root/usr/bin" "$root/usr/share/applications" \
  "$root/usr/share/icons/hicolor/512x512/apps" "$root/DEBIAN"
cp -a build/linux/x64/release/bundle/. "$bundle/"
install -m 755 tool/desktop/launch-linux.sh "$bundle/launch"
ln -s "../lib/$APP_NAME/launch" "$root/usr/bin/$APP_NAME"

entry="$root/usr/share/applications/$APP_NAME.desktop"
cat > "$entry" <<EOF
[Desktop Entry]
Type=Application
Name=$APP_NAME
Exec=$APP_NAME
Icon=$APP_NAME
Categories=Network;
Terminal=false
EOF
desktop-file-validate "$entry"
install -m 644 assets/icon/icon.png "$root/usr/share/icons/hicolor/512x512/apps/$APP_NAME.png"
cat > "$root/DEBIAN/control" <<EOF
Package: $APP_NAME
Version: $APP_VERSION
Architecture: amd64
Maintainer: Campus project <noreply@github.com>
Depends: libgtk-3-0, libsecret-1-0, libnotify4, libayatana-appindicator3-1
Description: Student community client for Campus
EOF
deb="$output/${APP_NAME}_${ASSET_VERSION}_amd64.deb"
dpkg-deb --root-owner-group --build "$root" "$deb"

rm -r "$root/DEBIAN"
ln -s "usr/lib/$APP_NAME/launch" "$root/AppRun"
ln -s "usr/share/applications/$APP_NAME.desktop" "$root/$APP_NAME.desktop"
ln -s "usr/share/icons/hicolor/512x512/apps/$APP_NAME.png" "$root/$APP_NAME.png"
(
  cd "$stage"
  curl --fail --location --retry 3 \
    https://github.com/AppImage/appimagetool/releases/download/1.9.1/appimagetool-x86_64.AppImage \
    --output appimagetool
  curl --fail --location --retry 3 \
    https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64 \
    --output runtime
  sha256sum --check <<'SUMS'
ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0  appimagetool
2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d  runtime
SUMS
  chmod +x appimagetool
  ARCH=x86_64 ./appimagetool --appimage-extract-and-run \
    --runtime-file runtime "$root" "$output/$APP_NAME-$ASSET_VERSION-linux-x86_64.AppImage"
)

sudo apt-get install -y "$deb"
cd "$stage"
export XDG_DATA_HOME="$stage/smoke-data"
xvfb-run -a dbus-run-session -- bash -e -s -- "$APP_NAME" "$output/$APP_NAME-$ASSET_VERSION-linux-x86_64.AppImage" <<'SMOKE'
openssl rand -hex 24 | gnome-keyring-daemon --unlock
launch() {
  local pid
  "$@" &
  pid=$!
  if ! timeout 30 xdotool search --sync --onlyvisible --pid "$pid" > /dev/null; then
    kill "$pid" 2>/dev/null || true
    echo "No Linux app window from $1" >&2
    exit 1
  fi
  kill "$pid"
  wait "$pid" || true
  echo "Opened visible Campus window from $1"
}
launch "$1"
# Extract once for the smoke so the PID is that of the actual Flutter process.
"$2" --appimage-extract > /dev/null
launch ./squashfs-root/AppRun
SMOKE
