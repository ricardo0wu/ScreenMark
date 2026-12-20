#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ScreenMark"
BUNDLE_ID="com.screenmark.app"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
INSTALL_TO_APPS=false

for arg in "$@"; do
  case "$arg" in
    --install) INSTALL_TO_APPS=true ;;
  esac
done

# Resolve persistent signing identity so macOS TCC permissions (Screen Recording / Accessibility)
# survive rebuilds instead of breaking on every ad-hoc cdhash change.
resolve_signing_identity() {
  if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
    echo "$CODESIGN_IDENTITY"
    return
  fi
  if security find-identity -p codesigning 2>/dev/null | grep -q '"ScreenMark Local Dev"'; then
    echo "ScreenMark Local Dev"
    return
  fi
  local valid_apple_id
  valid_apple_id="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application:[^"]*\|Apple Development:[^"]*\)".*/\1/p' | head -n 1 || true)"
  if [[ -n "$valid_apple_id" ]]; then
    echo "$valid_apple_id"
    return
  fi
  echo "-"
}

SIGN_IDENTITY="$(resolve_signing_identity)"

cd "$ROOT_DIR"

echo "[1/5] Building release binary..."
swift build -c release

BIN_PATH="$ROOT_DIR/.build/release/${APP_NAME}"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: Release binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "[2/5] Generating AppIcon.icns..."
rm -rf "$ICONSET_DIR" "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
swift "$ROOT_DIR/scripts/generate-icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"

echo "[3/5] Assembling ${APP_NAME}.app bundle..."
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"
chmod +x "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"

# Bundle SwiftPM localization resource bundle & native macOS .lproj directories
RESOURCE_BUNDLE_PATH="$ROOT_DIR/.build/release/ScreenMark_ScreenMarkCore.bundle"
if [[ -d "$RESOURCE_BUNDLE_PATH" ]]; then
  cp -R "$RESOURCE_BUNDLE_PATH" "$APP_BUNDLE/Contents/Resources/"
fi

for LOCALE in en zh-Hans; do
  mkdir -p "$APP_BUNDLE/Contents/Resources/${LOCALE}.lproj"
  if [[ -f "$ROOT_DIR/Sources/ScreenMarkCore/Resources/${LOCALE}.lproj/Localizable.strings" ]]; then
    cp "$ROOT_DIR/Sources/ScreenMarkCore/Resources/${LOCALE}.lproj/Localizable.strings" \
       "$APP_BUNDLE/Contents/Resources/${LOCALE}.lproj/Localizable.strings"
  fi
done

cat > "$APP_BUNDLE/Contents/Resources/en.lproj/InfoPlist.strings" <<'EOF'
"NSScreenCaptureUsageDescription" = "ScreenMark needs Screen Recording permission for full-screen/region screenshots and the real-time Screen Magnifier.";
EOF

cat > "$APP_BUNDLE/Contents/Resources/zh-Hans.lproj/InfoPlist.strings" <<'EOF'
"NSScreenCaptureUsageDescription" = "ScreenMark 需要录屏权限，用于实现全屏/框选截图以及实时屏幕放大镜。";
EOF

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh-Hans</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon.icns</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>ScreenMark needs Screen Recording permission for full-screen/region screenshots and the real-time Screen Magnifier.</string>
</dict>
</plist>
EOF

echo "[4/5] Applying codesign (identity: ${SIGN_IDENTITY})..."
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"

echo "[5/5] Verifying bundle signature & refreshing macOS icon cache..."
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
codesign -d -r- "$APP_BUNDLE" 2>&1 || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_BUNDLE" >/dev/null 2>&1 || true
touch "$APP_BUNDLE"

if [[ "$INSTALL_TO_APPS" == "true" ]]; then
  echo "Installing to /Applications/${APP_NAME}.app..."
  rm -rf "/Applications/${APP_NAME}.app"
  ditto "$APP_BUNDLE" "/Applications/${APP_NAME}.app"
  codesign --verify --deep --strict "/Applications/${APP_NAME}.app"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/${APP_NAME}.app" >/dev/null 2>&1 || true
  touch "/Applications/${APP_NAME}.app"
fi

echo "Built and verified: $APP_BUNDLE"
