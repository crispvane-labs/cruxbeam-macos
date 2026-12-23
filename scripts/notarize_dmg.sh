#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Cruxbeam"
VERSION="0.6.0"
DIST_DIR="$ROOT/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
DMG_NAME="$APP_NAME-$VERSION-macOS-arm64.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
PROFILE="cruxbeam-notary"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "error: --profile requires a keychain profile name" >&2
        exit 2
      fi
      PROFILE="$2"
      shift 2
      ;;
    *)
      echo "error: unknown option '$1' (supported: --profile <keychain-profile>)" >&2
      exit 2
      ;;
  esac
done

cd "$ROOT"

# 1. Build Developer ID signed (Hardened Runtime + secure timestamp) app & DMG
"$ROOT/scripts/create_installer_dmg.sh"

# Verify Developer ID signature + secure timestamp before contacting Apple Notary Service
SIG_INFO="$(codesign -dvvv "$APP_BUNDLE" 2>&1)"
if ! echo "$SIG_INFO" | grep -q "Authority=Developer ID Application:"; then
  echo "error: $APP_BUNDLE is not signed with a Developer ID Application certificate" >&2
  exit 1
fi
if ! echo "$SIG_INFO" | grep -q "Timestamp="; then
  echo "error: $APP_BUNDLE is missing a secure timestamp (--timestamp)" >&2
  exit 1
fi

# 2. Submit DMG to Apple Notary Service and wait for completion
echo "Submitting $DMG_NAME to Apple Notary Service using keychain profile '$PROFILE'..."
xcrun notarytool submit "$DMG_PATH" --keychain-profile "$PROFILE" --wait

# 3. Staple notarization ticket to both the .app bundle and the .dmg installer
xcrun stapler staple "$APP_BUNDLE"
xcrun stapler staple "$DMG_PATH"

# 4. Validate stapled tickets and Gatekeeper assessment
xcrun stapler validate "$APP_BUNDLE"
xcrun stapler validate "$DMG_PATH"
spctl -a -vvv -t exec "$APP_BUNDLE"

# 5. Refresh basename-only SHA-256 checksum after stapling modifies the DMG
(
  cd "$DIST_DIR"
  shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256"
)

echo "Notarization, stapling, and Gatekeeper validation succeeded:"
cat "$DMG_PATH.sha256"
