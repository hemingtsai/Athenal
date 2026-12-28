#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-debug}"
BUILD_FLAGS=()
if [[ -n "${ATHENAL_SWIFT_BUILD_FLAGS:-}" ]]; then
  BUILD_FLAGS=(${=ATHENAL_SWIFT_BUILD_FLAGS})
fi
if [[ -n "${ATHENAL_VERSION:-}" && ! "${ATHENAL_VERSION}" =~ ^[0-9A-Za-z][0-9A-Za-z.-]*$ ]]; then
  echo "Invalid ATHENAL_VERSION: ${ATHENAL_VERSION}" >&2
  exit 2
fi
if [[ -n "${ATHENAL_BUILD:-}" && ! "${ATHENAL_BUILD}" =~ ^[0-9]+$ ]]; then
  echo "Invalid ATHENAL_BUILD: ${ATHENAL_BUILD}" >&2
  exit 2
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
mkdir -p "$APP/Contents/Resources/Licenses"
cp "$ROOT/LICENSE-MIT" "$ROOT/LICENSE-APACHE" "$ROOT/THIRD_PARTY_NOTICES.md" \
  "$APP/Contents/Resources/Licenses/"

THIRD_PARTY_LICENSES="$APP/Contents/Resources/Licenses/ThirdParty"
mkdir -p \
  "$THIRD_PARTY_LICENSES/Ghostty" \
  "$THIRD_PARTY_LICENSES/libghostty-spm" \
  "$THIRD_PARTY_LICENSES/DisplayLink"
cp "$BIN_PATH/include/Licenses/ghostty/LICENSE" \
  "$THIRD_PARTY_LICENSES/Ghostty/LICENSE"
cp "$BIN_PATH/include/Licenses/ghostty/source.patch" \
  "$THIRD_PARTY_LICENSES/Ghostty/source.patch"
cp "$BIN_PATH/include/Licenses/libghostty-spm/LICENSE" \
  "$THIRD_PARTY_LICENSES/libghostty-spm/LICENSE"
cp "$BIN_PATH/include/Licenses/manifest.json" \
  "$THIRD_PARTY_LICENSES/GhosttyKit-manifest.json"
cp "$ROOT/Support/Licenses/DisplayLink/LICENSE" \
  "$THIRD_PARTY_LICENSES/DisplayLink/LICENSE"

if [[ -n "${ATHENAL_VERSION:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${ATHENAL_VERSION}" \
    "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${ATHENAL_VERSION}" \
    "$HELPER/Contents/Info.plist"
fi
if [[ -n "${ATHENAL_BUILD:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${ATHENAL_BUILD}" \
    "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${ATHENAL_BUILD}" \
    "$HELPER/Contents/Info.plist"
fi
# Distribution copies should not retain the build user's restrictive umask.
chmod -R go+rX "$APP"

# All builds, including release packages, use an ad-hoc signature. macOS will
# still require the user to allow the downloaded app on first launch.
codesign --force --deep --sign - "$HELPER" >/dev/null
codesign --force --deep --sign - "$APP" >/dev/null

echo "Built $APP"
