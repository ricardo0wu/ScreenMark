#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="${1:-$ROOT_DIR/build/ScreenMark.app}"

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "Error: App bundle not found: $APP_BUNDLE" >&2
  exit 1
fi

if [[ -z "${NOTARY_APPLE_ID:-}" || -z "${NOTARY_PASSWORD:-}" || -z "${NOTARY_TEAM_ID:-}" ]]; then
  echo "[notarize] Skipping notarization — set NOTARY_APPLE_ID, NOTARY_PASSWORD, and NOTARY_TEAM_ID to enable."
  exit 0
fi

ZIP_PATH="$(mktemp -t screenmark-notarize).zip"
trap 'rm -f "$ZIP_PATH"' EXIT

echo "[notarize] Creating upload zip..."
ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_PATH"

echo "[notarize] Submitting to Apple Notary Service..."
xcrun notarytool submit "$ZIP_PATH" \
  --apple-id "$NOTARY_APPLE_ID" \
  --password "$NOTARY_PASSWORD" \
  --team-id "$NOTARY_TEAM_ID" \
  --wait

echo "[notarize] Stapling ticket..."
xcrun stapler staple "$APP_BUNDLE"
echo "[notarize] Done: $APP_BUNDLE"