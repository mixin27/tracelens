#!/usr/bin/env bash
# Builds the Flutter example in profile and release mode for Android and checks
# that the VM bridge code is present in profile and absent (tree-shaken) in
# release. Run on a machine with the Android SDK.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/examples/flutter_issue_feed"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cd "$APP"
for mode in profile release; do
  flutter build apk "--$mode" --target-platform android-arm64 >/dev/null
  apk="build/app/outputs/flutter-apk/app-$mode.apk"
  unzip -o -q "$apk" 'lib/arm64-v8a/libapp.so' -d "$WORK/$mode"
  n="$(strings "$WORK/$mode/lib/arm64-v8a/libapp.so" | grep -c 'ext.tracelens.read' || true)"
  echo "$mode: ext.tracelens.read occurrences = $n"
  if [[ "$mode" == profile && "$n" == 0 ]]; then
    echo "FAIL: expected the bridge in profile builds"; exit 1
  fi
  if [[ "$mode" == release && "$n" != 0 ]]; then
    echo "FAIL: bridge code present in release build"; exit 1
  fi
done
echo "flutter release guard: OK"
