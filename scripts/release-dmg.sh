#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:-${ATHENAL_VERSION:-}}"
if [[ -z "$VERSION" ]]; then
  echo "usage: $0 <version> [build]" >&2
  exit 2
fi
VERSION="${VERSION#v}"
if [[ ! "$VERSION" =~ ^[0-9A-Za-z][0-9A-Za-z.-]*$ ]]; then
  echo "Invalid version: ${VERSION}" >&2
  exit 2
fi

BUILD="${2:-${ATHENAL_BUILD:-}}"
if [[ -z "$BUILD" ]]; then
  BUILD="$(git -C "$ROOT" rev-list --count HEAD)"
fi
if [[ ! "$BUILD" =~ ^[0-9]+$ ]]; then
  echo "Invalid build number: ${BUILD}" >&2
  exit 2
fi

cd "$ROOT"
if [[ -n "$(git status --porcelain)" ]]; then
  echo "warning: working tree is not clean; the release will include the current checkout" >&2
fi

APP="$ROOT/dist/Athenal.app"
HELPER="$APP/Contents/Library/LoginItems/Athenal Daemon.app"
if pgrep -f "$APP/Contents/MacOS/Athenal" >/dev/null 2>&1; then
  echo "warning: Athenal is running from $APP; quit it before using the DMG" >&2
fi

ATHENAL_VERSION="$VERSION" ATHENAL_BUILD="$BUILD" "$ROOT/scripts/bundle-app.sh" release

codesign --verify --deep --strict --verbose=2 "$APP"
signature_info="$(codesign -dv --verbose=2 "$APP" 2>&1 || true)"
if [[ "$signature_info" != *"Signature=adhoc"* ]]; then
  echo "The release app is not ad-hoc signed" >&2
  exit 1
fi
for plist in "$APP/Contents/Info.plist" "$HELPER/Contents/Info.plist"; do
  actual_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")"
  if [[ "$actual_version" != "$VERSION" ]]; then
    echo "Version mismatch in $plist: expected $VERSION, got $actual_version" >&2
    exit 1
  fi
done

STAGING="$(mktemp -d "${TMPDIR:-/tmp}/athenal-dmg.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
ditto "$APP" "$STAGING/Athenal.app"
ln -s /Applications "$STAGING/Applications"

ARCH="$(lipo -archs "$APP/Contents/MacOS/Athenal")"
MIN_OS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist")"
cat > "$STAGING/Installation.txt" <<EOF
Athenal $VERSION

Install
  1. Drag Athenal.app into the Applications folder.
  2. Open Athenal from Applications.

First launch and Gatekeeper
  This release is ad-hoc signed and has not been notarised by Apple. macOS will
  warn that it cannot verify the app on first launch. Open System Settings >
  Privacy & Security, find the security section, and choose Open Anyway for
  Athenal. You can also Control-click Athenal in Applications, choose Open, and
  confirm the dialog.

Requirements
  macOS $MIN_OS or later ($ARCH).

Project and license
  https://github.com/hemingtsai/Athenal
  MIT OR Apache-2.0. License and third-party notices are in
  Athenal.app/Contents/Resources/Licenses.
EOF
chmod 644 "$STAGING/Installation.txt"

DMG_NAME="Athenal-${VERSION}.dmg"
DMG_PATH="$ROOT/dist/$DMG_NAME"
rm -f "$DMG_PATH" "$DMG_PATH.sha256"
if diskutil image create from --help >/dev/null 2>&1; then
  diskutil image create from --format UDZO --volumeName "Athenal $VERSION" \
    "$STAGING" "$DMG_PATH" >/dev/null
else
  hdiutil create -volname "Athenal $VERSION" -srcfolder "$STAGING" -ov \
    -format UDZO "$DMG_PATH" >/dev/null
fi

CHECKSUM="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"
printf '%s  %s\n' "$CHECKSUM" "$DMG_NAME" > "$DMG_PATH.sha256"

echo "Built $DMG_PATH"
echo "Built $DMG_PATH.sha256"
echo "SHA-256: $CHECKSUM"
