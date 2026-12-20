#!/bin/bash
# Checks the tools TonoTap needs, then builds it.
set -euo pipefail

cd "$(dirname "$0")"

fail() { echo "ERROR: $1" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || fail "TonoTap is a macOS app. This is $(uname -s)."

MACOS_MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
[ "$MACOS_MAJOR" -ge 14 ] || fail "macOS 14 or later is required. You have $(sw_vers -productVersion)."

[ "$(uname -m)" = "arm64" ] || echo "WARNING: TonoTap is built and tested on Apple Silicon only. This Mac is $(uname -m)."

command -v swift >/dev/null 2>&1 || fail "Swift was not found. Install a recent Xcode, or run: xcode-select --install"

echo "macOS $(sw_vers -productVersion), $(swift --version 2>&1 | head -1)"
echo "Building (the first build downloads dependencies and takes a few minutes)..."
swift build

cat <<'NEXT'

Build finished.

  swift run            start the app
  swift test           run the tests
  ./scripts/build.sh   make TonoTap.app and a DMG in .build/release/

On first start, grant Microphone and Accessibility, then open Providers and
either download a Local Whisper model or paste an API key.
NEXT
