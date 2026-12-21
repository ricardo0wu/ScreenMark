#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ScreenMark"
BUNDLE_ID="com.screenmark.app"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
INSTALL_TO_APPS=false
FORCE_AD_HOC=false
BUILD_UNIVERSAL=false
RUN_SELF_CHECK_UI=false
SELF_CHECK_DIR=""
APP_VERSION=""
BUILD_NUMBER="${BUILD_NUMBER:-1}"
SPARKLE_FEED_URL="${SPARKLE_FEED_URL:-https://github.com/ricardo0wu/ScreenMark/releases/latest/download/appcast.xml}"

if [[ -f "$ROOT_DIR/VERSION" ]]; then
  APP_VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
fi
if [[ -z "$APP_VERSION" ]]; then
  APP_VERSION="1.0.0"
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --install)
      INSTALL_TO_APPS=true
      shift
      ;;
    --ad-hoc)
      FORCE_AD_HOC=true
      shift
      ;;
    --universal)
      BUILD_UNIVERSAL=true
      shift
      ;;
    --self-check-ui)
      RUN_SELF_CHECK_UI=true
      if [[ $# -gt 1 && "$2" != --* ]]; then
        SELF_CHECK_DIR="$2"
        shift 2
      else
        SELF_CHECK_DIR="$BUILD_DIR/selfcheck-ui"
        shift
      fi
      ;;
    --version)
      if [[ $# -lt 2 ]]; then
        echo "Error: --version requires a value" >&2
        exit 1
      fi
      APP_VERSION="$2"
      shift 2
      ;;
    --version=*)
      APP_VERSION="${1#*=}"
      shift
      ;;
    --build)
      if [[ $# -lt 2 ]]; then
        echo "Error: --build requires a value" >&2
        exit 1
      fi
      BUILD_NUMBER="$2"
      shift 2
      ;;
    --build=*)
      BUILD_NUMBER="${1#*=}"
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--install] [--ad-hoc] [--universal] [--self-check-ui [dir]] [--version <ver>] [--build <num>]"
      exit 0
      ;;
    *)
      echo "Error: Unknown argument: $1" >&2
      echo "Usage: $0 [--install] [--ad-hoc] [--universal] [--self-check-ui [dir]] [--version <ver>] [--build <num>]" >&2
      exit 1
      ;;
  esac
done

resolve_signing_identity() {
  if [[ "$FORCE_AD_HOC" == "true" ]]; then
    echo "-"
    return
  fi
  if [[ -n "${DEVELOPER_ID:-}" ]]; then
    echo "$DEVELOPER_ID"
    return
  fi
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
USE_HARDENED_RUNTIME=false
if [[ "$SIGN_IDENTITY" != "-" && "$FORCE_AD_HOC" != "true" ]]; then
  USE_HARDENED_RUNTIME=true
fi

cd "$ROOT_DIR"

if [[ "$BUILD_UNIVERSAL" == "true" ]]; then
  echo "[1/6] Building universal release binary (arm64 + x86_64)..."
  swift build -c release --arch arm64 --arch x86_64
else
  echo "[1/6] Building release binary (host architecture)..."
  swift build -c release
fi

BIN_PATH="$ROOT_DIR/.build/release/${APP_NAME}"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: Release binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "[2/6] Generating AppIcon.icns..."
rm -rf "$ICONSET_DIR" "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
swift "$ROOT_DIR/scripts/generate-icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"

echo "[3/6] Assembling ${APP_NAME}.app bundle..."
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"
chmod +x "$APP_BUNDLE/Contents/MacOS/${APP_NAME}"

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
"NSScreenCaptureUsageDescription" = "ScreenMark needs Screen Recording permission for full-screen and region screenshots, region screen recording to MP4, and the real-time Screen Magnifier.";
"NSMicrophoneUsageDescription" = "ScreenMark can optionally record your microphone during region screen recording for voice narration. You can turn this off in the recording toolbar.";
EOF

cat > "$APP_BUNDLE/Contents/Resources/zh-Hans.lproj/InfoPlist.strings" <<'EOF'
"NSScreenCaptureUsageDescription" = "ScreenMark 需要录屏权限，用于全屏/框选截图、框选区域录屏（导出 MP4）以及实时屏幕放大镜。";
"NSMicrophoneUsageDescription" = "区域录屏时可选择录制麦克风以配音讲解；可在录屏工具栏中关闭。仅在你开启麦克风时才会访问。";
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
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>ScreenMark needs Screen Recording permission for full-screen and region screenshots, region screen recording to MP4, and the real-time Screen Magnifier.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>ScreenMark can optionally record your microphone during region screen recording for voice narration. You can turn this off in the recording toolbar.</string>
    <key>SUFeedURL</key>
    <string>${SPARKLE_FEED_URL}</string>
    <key>SUEnableAutomaticChecks</key>
    <false/>
</dict>
</plist>
EOF

echo "[4/6] Applying codesign (identity: ${SIGN_IDENTITY}, hardened: ${USE_HARDENED_RUNTIME})..."
CODESIGN_ARGS=(--force --deep --sign "$SIGN_IDENTITY")
if [[ "$USE_HARDENED_RUNTIME" == "true" ]]; then
  CODESIGN_ARGS+=(--options runtime --timestamp)
fi
if [[ -f "$ROOT_DIR/scripts/ScreenMark.entitlements" ]]; then
  CODESIGN_ARGS+=(--entitlements "$ROOT_DIR/scripts/ScreenMark.entitlements")
fi
codesign "${CODESIGN_ARGS[@]}" "$APP_BUNDLE"

echo "[5/6] Verifying bundle signature & refreshing macOS icon cache..."
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
codesign -d -r- "$APP_BUNDLE" 2>&1 || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_BUNDLE" >/dev/null 2>&1 || true
touch "$APP_BUNDLE"

if [[ "$RUN_SELF_CHECK_UI" == "true" ]]; then
  echo "[6/6] Running --self-check-ui snapshots to ${SELF_CHECK_DIR}..."
  mkdir -p "$SELF_CHECK_DIR"
  "$APP_BUNDLE/Contents/MacOS/${APP_NAME}" --self-check-ui "$SELF_CHECK_DIR"
  rm -rf "$SELF_CHECK_DIR"
  echo "Self-check UI snapshots OK (artifacts cleaned)."
else
  echo "[6/6] Skipping self-check UI (pass --self-check-ui to validate)."
fi

if [[ "$INSTALL_TO_APPS" == "true" ]]; then
  echo "Installing to /Applications/${APP_NAME}.app..."
  rm -rf "/Applications/${APP_NAME}.app"
  ditto "$APP_BUNDLE" "/Applications/${APP_NAME}.app"
  codesign --verify --deep --strict "/Applications/${APP_NAME}.app"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/${APP_NAME}.app" >/dev/null 2>&1 || true
  touch "/Applications/${APP_NAME}.app"
fi

echo "Built and verified: $APP_BUNDLE"
if [[ "$BUILD_UNIVERSAL" == "true" ]]; then
  echo "Architectures: $(lipo -archs "$APP_BUNDLE/Contents/MacOS/${APP_NAME}" 2>/dev/null || echo 'single')"
fi