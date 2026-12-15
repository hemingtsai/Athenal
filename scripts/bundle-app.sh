#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-debug}"
BUILD_FLAGS=()
if [[ -n "${ATHENAL_SWIFT_BUILD_FLAGS:-}" ]]; then
  BUILD_FLAGS=(${=ATHENAL_SWIFT_BUILD_FLAGS})
fi

cd "$ROOT"
swift build -c "$CONFIG" "${BUILD_FLAGS[@]}"
BIN_PATH="$(swift build -c "$CONFIG" "${BUILD_FLAGS[@]}" --show-bin-path)"

APP="$ROOT/dist/Athenal.app"
HELPER="$APP/Contents/Library/LoginItems/Athenal Daemon.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
mkdir -p "$HELPER/Contents/MacOS" "$HELPER/Contents/Resources"

cp "$BIN_PATH/Athenal" "$APP/Contents/MacOS/Athenal"
cp "$BIN_PATH/AthenalDaemon" "$HELPER/Contents/MacOS/AthenalDaemon"
cp "$BIN_PATH/athenal-pty-exec" "$APP/Contents/Helpers/athenal-pty-exec"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Support/DaemonInfo.plist" "$HELPER/Contents/Info.plist"

for bundle in "$BIN_PATH"/*_GhosttyTerminal.bundle; do
  [[ -d "$bundle" ]] || continue
  cp -R "$bundle" "$APP/Contents/Resources/"
done

for bundle in "$BIN_PATH"/*_AthenalCore.bundle; do
  [[ -d "$bundle" ]] || continue
  cp -R "$bundle" "$APP/Contents/Resources/"
  cp -R "$bundle" "$HELPER/Contents/Resources/"
done

cp -R "$ROOT/Support/Fonts" "$APP/Contents/Resources/Fonts"
cp "$ROOT/Support/Athenal.icns" "$APP/Contents/Resources/Athenal.icns"

# All builds, including release packages, use an ad-hoc signature. macOS will
# still require the user to allow the downloaded app on first launch.
codesign --force --deep --sign - "$HELPER" >/dev/null
codesign --force --deep --sign - "$APP" >/dev/null

echo "Built $APP"
