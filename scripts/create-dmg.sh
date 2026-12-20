#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="${1:-$ROOT_DIR/build/ScreenMark.app}"
VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION" 2>/dev/null || echo "1.0.0")"
DMG_DIR="$ROOT_DIR/build"
DMG_NAME="ScreenMark-${VERSION}.dmg"
DMG_PATH="$DMG_DIR/$DMG_NAME"
STAGE="$DMG_DIR/dmg-stage"

rm -rf "$STAGE" "$DMG_PATH"
mkdir -p "$STAGE"
cp -R "$APP_BUNDLE" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

if command -v create-dmg >/dev/null 2>&1; then
  create-dmg \
    --volname "ScreenMark" \
    --window-pos 200 120 \
    --window-size 640 420 \
    --icon-size 96 \
  --app-drop-link 420 220 \
    "$DMG_PATH" \
    "$STAGE"
else
  echo "[create-dmg] create-dmg not found — using hdiutil fallback"
  hdiutil create -volname "ScreenMark" -srcfolder "$STAGE" -ov -format UDZO "$DMG_PATH"
fi

rm -rf "$STAGE"
echo "Created: $DMG_PATH"