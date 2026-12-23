#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Cruxbeam"
VERSION="0.5.0"
DIST_DIR="$ROOT/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
DMG_NAME="$APP_NAME-$VERSION-macOS-arm64.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
ADHOC_ONLY="${1:-}"

cd "$ROOT"

# Build the .app bundle
"$ROOT/scripts/build_app.sh"

# For zero-PII audit/shareable builds (--adhoc), strip any personal signing certificate
# and re-sign cleanly ad-hoc so zero developer legal name or Team ID appears in the DMG.
if [[ "$ADHOC_ONLY" == "--adhoc" ]]; then
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

codesign --verify --deep --strict "$APP_BUNDLE"

STAGE_DIR="$(mktemp -d /tmp/cruxbeam-dmg-stage.XXXXXX)"
trap 'rm -rf "$STAGE_DIR"' EXIT

ditto "$APP_BUNDLE" "$STAGE_DIR/$APP_NAME.app"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$DMG_PATH"
hdiutil create \
  -volname "$APP_NAME $VERSION" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH" >/dev/null

shasum -a 256 "$DMG_PATH" > "$DMG_PATH.sha256"
echo "Created installer: $DMG_PATH"
cat "$DMG_PATH.sha256"
