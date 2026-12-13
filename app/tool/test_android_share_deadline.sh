#!/usr/bin/env bash
# Checks the Android share result gate without building an APK or using Android.
set -euo pipefail
app="$(cd "$(dirname "$0")/.." && pwd)"
classes="$(mktemp -d)"
trap 'rm -rf "$classes"' EXIT
java -m jdk.compiler/com.sun.tools.javac.Main -d "$classes"   "$app/android/app/src/main/java/io/github/romanandr/campus/AssistantShareReadDeadline.java"   "$app/tool/android/AssistantShareReadDeadlineCheck.java"
java -cp "$classes" io.github.romanandr.campus.AssistantShareReadDeadlineCheck
