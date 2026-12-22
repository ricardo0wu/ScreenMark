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

DOCS_EN="$ROOT_DIR/docs/images/en"
DOCS_ZH="$ROOT_DIR/docs/images/zh"
mkdir -p "$DOCS_EN" "$DOCS_ZH"

copy_if_exists() {
  local src="$1" dest_en="$2" dest_zh="$3"
  if [[ -f "$BUILD_DIR/en/$src" && -f "$BUILD_DIR/zh/$src" ]]; then
    cp "$BUILD_DIR/en/$src" "$DOCS_EN/$dest_en"
    cp "$BUILD_DIR/zh/$src" "$DOCS_ZH/$dest_zh"
    echo "[showcase] docs/images/{en,zh}/$dest_en"
  else
    echo "[showcase] skip $src (missing in build output)" >&2
  fi
}

copy_if_exists "ui-clothesline.png" "clothesline.png" "clothesline.png"

echo "Showcase PNGs written under $BUILD_DIR; clothesline synced to docs/images/"