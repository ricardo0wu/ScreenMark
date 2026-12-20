#!/usr/bin/env bash
set -euo pipefail
# Sparkle 2 appcast generator stub.
# Owner credentials required: SPARKLE_PRIVATE_KEY, generate with Sparkle generate_keys.
# Usage: ./scripts/generate-appcast.sh build/ScreenMark.app
#
# Placeholder feed URL baked into Info.plist:
# https://github.com/ricardo0wu/ScreenMark/releases/latest/download/appcast.xml

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="${1:-$ROOT_DIR/build/ScreenMark.app}"
VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
OUT="$ROOT_DIR/build/appcast.xml"

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "Error: bundle not found: $APP_BUNDLE" >&2
  exit 1
fi

if [[ -z "${SPARKLE_PRIVATE_KEY:-}" ]]; then
  echo "[appcast] Writing placeholder appcast (unsigned). Set SPARKLE_PRIVATE_KEY for signed releases."
fi

BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP_BUNDLE/Contents/Info.plist")"
cat > "$OUT" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>ScreenMark</title>
    <item>
      <title>ScreenMark ${VERSION}</title>
      <sparkle:version>${BUILD}</sparkle:version>
      <sparkle:shortVersionString>${VERSION}</sparkle:shortVersionString>
      <description><![CDATA[ScreenMark ${VERSION} release. Replace enclosure URL after uploading DMG.]]></description>
      <pubDate>$(date -u +"%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <enclosure url="https://github.com/ricardo0wu/ScreenMark/releases/download/v${VERSION}/ScreenMark-${VERSION}.dmg"
                 sparkle:version="${BUILD}"
                 sparkle:shortVersionString="${VERSION}"
                 length="0"
                 type="application/octet-stream"/>
    </item>
  </channel>
</rss>
EOF

echo "Wrote placeholder appcast: $OUT"