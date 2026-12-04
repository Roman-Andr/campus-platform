#!/usr/bin/env bash
set -euo pipefail

output=build/desktop-packages
mkdir -p "$output"
stage=$(mktemp -d)
mount_point=$(mktemp -d)
pid=
mounted=
cleanup() {
  if [[ -n "$pid" ]]; then
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  fi
  rm -rf "$stage"
  if [[ -n "$mounted" ]]; then
    # macOS services may still hold the bundle open after its process exits.
    for delay in 1 2 4; do
      if hdiutil detach "$mount_point"; then
        rm -rf "$mount_point"
        return
      fi
      sleep "$delay"
    done
    hdiutil detach -force "$mount_point"
  fi
  rm -rf "$mount_point"
}
trap cleanup EXIT

apps=(build/macos/Build/Products/Release/*.app)
[[ ${#apps[@]} -eq 1 && -d "${apps[0]}" ]]
bundle="$stage/$APP_NAME.app"
ditto "${apps[0]}" "$bundle"
ln -s /Applications "$stage/Applications"
executable=$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$bundle/Contents/Info.plist")
for binary in "$bundle/Contents/MacOS/$executable" \
  "$bundle"/Contents/Frameworks/*.framework/Versions/A/* \
  "$bundle"/Contents/Frameworks/*.dylib; do
  if [[ -f "$binary" ]] && [[ $(file -b "$binary") == *Mach-O* ]]; then
    lipo "$binary" -verify_arch arm64 x86_64
  fi
done

image="$output/$APP_NAME-$ASSET_VERSION-macos-universal.dmg"
hdiutil create -srcfolder "$stage" -volname "$APP_NAME" -format UDZO "$image"
hdiutil attach -nobrowse -readonly -mountpoint "$mount_point" "$image"
mounted=1
"$mount_point/$APP_NAME.app/Contents/MacOS/$executable" > "$RUNNER_TEMP/campus-macos.log" 2>&1 &
pid=$!
sleep 10
cat "$RUNNER_TEMP/campus-macos.log"
kill -0 "$pid"
if grep -q 'Unhandled Exception' "$RUNNER_TEMP/campus-macos.log"; then exit 1; fi
echo 'macOS app launched from the mounted DMG and stayed running.'
