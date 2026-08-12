#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACKAGE_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_NAME="LoadTestAnalyzer"
APP_BUNDLE="$PACKAGE_ROOT/dist/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
CACHE_ROOT="${TMPDIR:-/tmp}/load-test-analyzer"
ICONSET_DIR="$CACHE_ROOT/AppIcon.iconset"
ICON_FILE="$CACHE_ROOT/AppIcon.icns"

export SWIFTPM_MODULECACHE_OVERRIDE="$CACHE_ROOT/swiftpm-module-cache"
export CLANG_MODULE_CACHE_PATH="$CACHE_ROOT/clang-module-cache"

mkdir -p "$SWIFTPM_MODULECACHE_OVERRIDE" "$CLANG_MODULE_CACHE_PATH" "$ICONSET_DIR"

swift build \
  --package-path "$PACKAGE_ROOT" \
  --configuration release

BIN_DIR="$(swift build \
  --package-path "$PACKAGE_ROOT" \
  --configuration release \
  --show-bin-path)"

mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
swift "$PACKAGE_ROOT/Scripts/generate-icon.swift" "$ICONSET_DIR"
iconutil --convert icns "$ICONSET_DIR" --output "$ICON_FILE"
install -m 755 "$BIN_DIR/$APP_NAME" "$MACOS_DIR/$APP_NAME"
install -m 644 "$PACKAGE_ROOT/AppBundle/Info.plist" "$CONTENTS_DIR/Info.plist"
install -m 644 "$ICON_FILE" "$RESOURCES_DIR/AppIcon.icns"

plutil -lint "$CONTENTS_DIR/Info.plist"
codesign --force --deep --sign - --timestamp=none "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "$APP_BUNDLE"
