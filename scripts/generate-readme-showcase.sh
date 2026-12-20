#!/usr/bin/env bash
set -euo pipefail
# Regenerates README product showcase PNGs (EN + zh) via --self-check-ui snapshots.
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build/selfcheck-readme"
APP="$ROOT_DIR/build/ScreenMark.app"

if [[ ! -d "$APP" ]]; then
  echo "Building ad-hoc app bundle first..."
  "$ROOT_DIR/scripts/package-app.sh" --ad-hoc
fi

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR/en" "$BUILD_DIR/zh"

for LOCALE in en zh-Hans; do
  OUT_SUB="en"
  [[ "$LOCALE" == "zh-Hans" ]] && OUT_SUB="zh"
  LOCALE_DIR="$BUILD_DIR/$OUT_SUB"
  echo "[showcase] Rendering $OUT_SUB UI snapshots..."
  "$APP/Contents/MacOS/ScreenMark" --self-check-ui "$LOCALE_DIR"
done

echo "Showcase PNGs written under $BUILD_DIR"
echo "Copy into docs/images/en and docs/images/zh as needed for README refresh."