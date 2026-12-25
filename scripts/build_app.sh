#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Cruxbeam"
VERSION="0.6.1"
BUILD_NUMBER="12"
DIST_DIR="$ROOT/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
ADHOC_ONLY=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --adhoc)
      ADHOC_ONLY=1
      shift
      ;;
    *)
      echo "error: unknown option '$1' (supported: --adhoc)" >&2
      exit 2
      ;;
  esac
done

cd "$ROOT"
swift build --disable-sandbox --arch arm64 -c release

BIN_PATH="$(swift build --disable-sandbox --arch arm64 -c release --show-bin-path)/CruxbeamMac"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "error: release binary not found at $BIN_PATH" >&2
  exit 1
fi

STAGE_APP="$(mktemp -d /tmp/cruxbeam-app-stage.XXXXXX)/$APP_NAME.app"
trap 'rm -rf "$(dirname "$STAGE_APP")"' EXIT

mkdir -p "$STAGE_APP/Contents/MacOS" "$STAGE_APP/Contents/Resources"
cp "$BIN_PATH" "$STAGE_APP/Contents/MacOS/$APP_NAME"
chmod +x "$STAGE_APP/Contents/MacOS/$APP_NAME"

# Strip Mach-O debug-map symbols (N_OSO) so zero local developer source/object paths remain in the binary.
strip -S "$STAGE_APP/Contents/MacOS/$APP_NAME"

if [[ -d "$ROOT/Assets/Assets.xcassets" ]] && command -v xcrun >/dev/null 2>&1; then
  if ! xcrun actool "$ROOT/Assets/Assets.xcassets" \
    --compile "$STAGE_APP/Contents/Resources" \
    --platform macosx \
    --minimum-deployment-target 14.0 \
    --app-icon AppIcon \
    --output-partial-info-plist "$(dirname "$STAGE_APP")/icon-info.plist" >/dev/null; then
    echo "warning: actool failed to compile Assets.xcassets; falling back to AppIcon.icns" >&2
  fi
fi

if [[ ! -f "$STAGE_APP/Contents/Resources/AppIcon.icns" && -f "$ROOT/Assets/AppIcon.icns" ]]; then
  cp "$ROOT/Assets/AppIcon.icns" "$STAGE_APP/Contents/Resources/AppIcon.icns"
fi

cat > "$STAGE_APP/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>Cruxbeam</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIconName</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.crispvanelabs.cruxbeam</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Cruxbeam</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$VERSION</string>
  <key>CFBundleVersion</key>
  <string>$BUILD_NUMBER</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSAccessibilityUsageDescription</key>
  <string>Cruxbeam uses Accessibility to locate the active cell in supported spreadsheet apps and draw a local crosshair. No spreadsheet contents leave this Mac.</string>
  <key>NSScreenCaptureUsageDescription</key>
  <string>Cruxbeam captures only the active foreground spreadsheet window to render pixel-exact highlight styles. Captured pixels stay on this Mac.</string>
</dict>
</plist>
EOF

plutil -lint "$STAGE_APP/Contents/Info.plist" >/dev/null

SIGN_HASH=""
if [[ "$ADHOC_ONLY" -eq 0 ]] && command -v security >/dev/null 2>&1; then
  SIGN_HASH="$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Developer ID Application:/ {print $2; exit}')"
  if [[ -z "$SIGN_HASH" ]]; then
    SIGN_HASH="$(security find-identity -v -p codesigning 2>/dev/null | awk '/"Apple Development:/ {print $2; exit}')"
  fi
fi

if [[ -n "$SIGN_HASH" ]]; then
  codesign --force --deep --options runtime --timestamp --sign "$SIGN_HASH" "$STAGE_APP"
else
  codesign --force --deep --options runtime --sign - "$STAGE_APP"
fi

mkdir -p "$DIST_DIR"
rm -rf "$APP_BUNDLE"
ditto "$STAGE_APP" "$APP_BUNDLE"
echo "Built $APP_BUNDLE"
