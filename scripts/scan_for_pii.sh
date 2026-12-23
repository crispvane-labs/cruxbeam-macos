#!/usr/bin/env bash
set -euo pipefail

TARGET="${1:-}"
if [[ -z "$TARGET" || ! -e "$TARGET" ]]; then
  echo "Usage: scan_for_pii.sh <app-bundle-or-directory>" >&2
  exit 2
fi

FAIL=0

# 1. Scan all files (including compiled Mach-O strings) for local home-directory path leaks
if strings -a "$TARGET"/Contents/MacOS/* 2>/dev/null | grep -E '/Users/[^/]+/|/home/[^/]+/' >/dev/null; then
  echo "error: local home-directory path found in Mach-O binary strings" >&2
  FAIL=1
fi

if grep -R -I -E '/Users/[^/]+/|/home/[^/]+/' "$TARGET" >/dev/null 2>&1; then
  echo "error: local home-directory path found in bundle text/plist files" >&2
  FAIL=1
fi

# 2. For ad-hoc zero-PII bundles, confirm no personal signing authority or TeamIdentifier is embedded
if [[ -d "$TARGET/Contents/_CodeSignature" ]]; then
  SIG_INFO="$(codesign -dvvv "$TARGET" 2>&1 || true)"
  if echo "$SIG_INFO" | grep -E '^TeamIdentifier=[A-Z0-9]+' >/dev/null; then
    echo "error: non-empty TeamIdentifier embedded in zero-PII bundle" >&2
    FAIL=1
  fi
fi

if [[ "$FAIL" -ne 0 ]]; then
  exit 1
fi

echo "Zero-PII scan passed: $TARGET"
