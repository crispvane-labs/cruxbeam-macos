#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Cruxbeam"
VERSION="0.6.0"
DIST_DIR="$ROOT/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
DMG_NAME="$APP_NAME-$VERSION-macOS-arm64.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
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

if [[ "$ADHOC_ONLY" -eq 1 ]]; then
  "$ROOT/scripts/build_app.sh" --adhoc
  "$ROOT/scripts/scan_for_pii.sh" "$APP_BUNDLE"
else
  "$ROOT/scripts/build_app.sh"
fi

codesign --verify --deep --strict "$APP_BUNDLE"

STAGE_DIR="$(mktemp -d /tmp/cruxbeam-dmg-stage.XXXXXX)"
MOUNT_DIR="$(mktemp -d /tmp/cruxbeam-dmg-mount.XXXXXX)"
VERIFIED=0

cleanup() {
  if [[ -d "$MOUNT_DIR" ]]; then
    if command -v diskutil >/dev/null 2>&1; then
      diskutil eject "$MOUNT_DIR" >/dev/null 2>&1 || diskutil unmount "$MOUNT_DIR" >/dev/null 2>&1 || true
    fi
    if command -v hdiutil >/dev/null 2>&1; then
      hdiutil detach "$MOUNT_DIR" >/dev/null 2>&1 || true
    fi
    rm -rf "$MOUNT_DIR"
  fi
  rm -rf "$STAGE_DIR"
  if [[ "$VERIFIED" -eq 0 ]]; then
    rm -f "$DMG_PATH" "$DMG_PATH.sha256"
  fi
}
trap cleanup EXIT

ditto "$APP_BUNDLE" "$STAGE_DIR/$APP_NAME.app"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$DMG_PATH" "$DMG_PATH.sha256"

create_dmg() {
  if command -v diskutil >/dev/null 2>&1 && diskutil image create from --help >/dev/null 2>&1; then
    if diskutil image create from --format UDZO --volumeName "$APP_NAME $VERSION" "$STAGE_DIR" "$DMG_PATH" >/dev/null; then
      return 0
    fi
    echo "warning: diskutil image create failed; falling back to hdiutil create" >&2
  fi
  hdiutil create \
    -volname "$APP_NAME $VERSION" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -fs APFS \
    -format UDZO \
    "$DMG_PATH" >/dev/null
}

verify_dmg() {
  if command -v diskutil >/dev/null 2>&1 && diskutil image info "$DMG_PATH" >/dev/null 2>&1; then
    :
  elif command -v hdiutil >/dev/null 2>&1; then
    hdiutil verify "$DMG_PATH" >/dev/null
  else
    echo "error: neither diskutil nor hdiutil is available to verify the DMG" >&2
    return 1
  fi
}

attach_dmg() {
  if command -v diskutil >/dev/null 2>&1 && diskutil image attach --help >/dev/null 2>&1; then
    if diskutil image attach --mountPoint "$MOUNT_DIR" --nobrowse --readOnly "$DMG_PATH" >/dev/null; then
      return 0
    fi
    echo "warning: diskutil image attach failed; falling back to hdiutil attach" >&2
  fi
  hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT_DIR" "$DMG_PATH" >/dev/null
}

create_dmg
verify_dmg
attach_dmg

if [[ ! -d "$MOUNT_DIR/$APP_NAME.app" ]]; then
  echo "error: mounted DMG is missing $APP_NAME.app" >&2
  exit 1
fi
if [[ ! -L "$MOUNT_DIR/Applications" ]]; then
  echo "error: mounted DMG is missing Applications symlink" >&2
  exit 1
fi
codesign --verify --deep --strict "$MOUNT_DIR/$APP_NAME.app"
if [[ "$ADHOC_ONLY" -eq 1 ]]; then
  "$ROOT/scripts/scan_for_pii.sh" "$MOUNT_DIR/$APP_NAME.app"
fi

# Write basename-only SHA-256 checksum (never embedding local developer paths)
(
  cd "$DIST_DIR"
  shasum -a 256 "$DMG_NAME" > "$DMG_NAME.sha256"
)

VERIFIED=1
echo "Created installer: $DMG_PATH"
cat "$DMG_PATH.sha256"
