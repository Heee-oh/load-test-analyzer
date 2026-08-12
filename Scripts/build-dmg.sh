#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACKAGE_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_NAME="LoadTestAnalyzer"
APP_BUNDLE="$PACKAGE_ROOT/dist/$APP_NAME.app"
INFO_PLIST="$PACKAGE_ROOT/AppBundle/Info.plist"
DIST_DIR="$PACKAGE_ROOT/dist"
STAGING_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/load-test-analyzer-dmg.XXXXXX")"
STAGING_VOLUME="$STAGING_ROOT/Load Test Analyzer"

cleanup() {
  rm -rf "$STAGING_ROOT"
}
trap cleanup EXIT

"$SCRIPT_DIR/build-app.sh"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO_PLIST")"
ARCHS="$(lipo -archs "$APP_BUNDLE/Contents/MacOS/$APP_NAME")"
if [[ "$ARCHS" == *"arm64"* && "$ARCHS" == *"x86_64"* ]]; then
  ARCH_NAME="universal"
else
  ARCH_NAME="${ARCHS// /-}"
fi

DMG_NAME="$APP_NAME-$VERSION-$ARCH_NAME.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"

mkdir -p "$STAGING_VOLUME"
ditto "$APP_BUNDLE" "$STAGING_VOLUME/$APP_NAME.app"
ln -s /Applications "$STAGING_VOLUME/Applications"

hdiutil create \
  -volname "Load Test Analyzer" \
  -srcfolder "$STAGING_VOLUME" \
  -format UDZO \
  -ov \
  "$DMG_PATH"

hdiutil verify "$DMG_PATH"
(
  cd "$DIST_DIR"
  shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256"
)

echo "$DMG_PATH"
echo "$DMG_PATH.sha256"
