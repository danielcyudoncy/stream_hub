#!/usr/bin/env bash
set -euo pipefail

# Packages the macOS release app bundle into a drag-to-Applications DMG at
# web/releases/StreamHubPro.dmg.
#
# Usage:
#   ./tools/build_macos_dmg.sh            # package existing release build
#   ./tools/build_macos_dmg.sh --build    # run flutter build macos --release first

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_PATH="$ROOT_DIR/build/macos/Build/Products/Release/stream_hub.app"
DMG_PATH="$ROOT_DIR/web/releases/StreamHubPro.dmg"
STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/streamhub_dmg.XXXXXX")"

cleanup() {
  rm -rf "$STAGE_DIR"
}
trap cleanup EXIT

if [[ "${1:-}" == "--build" ]]; then
  echo "Building macOS release app..."
  DART_DEFINE_ARGS=()
  if [[ -f "$ROOT_DIR/dart_defines.json" ]]; then
    echo "Using dart_defines.json"
    DART_DEFINE_ARGS+=(--dart-define-from-file="$ROOT_DIR/dart_defines.json")
  else
    echo "WARNING: dart_defines.json not found; TMDB_API_KEY and other defines will be empty." >&2
  fi
  (cd "$ROOT_DIR" && flutter build macos --release "${DART_DEFINE_ARGS[@]}")
fi

if [[ ! -d "$APP_PATH" ]]; then
  echo "ERROR: macOS app bundle not found at $APP_PATH" >&2
  echo "Run: flutter build macos --release" >&2
  exit 1
fi

echo "Staging StreamHub Pro.app and Applications symlink..."
cp -R "$APP_PATH" "$STAGE_DIR/StreamHub Pro.app"
ln -s /Applications "$STAGE_DIR/Applications"

mkdir -p "$(dirname "$DMG_PATH")"
rm -f "$DMG_PATH"

echo "Creating DMG at $DMG_PATH..."
hdiutil create \
  -volname "StreamHub Pro" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

DMG_SIZE="$(wc -c < "$DMG_PATH" | tr -d '[:space:]')"
DMG_SHA256="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"

echo "Created macOS DMG:"
echo "  path:   $DMG_PATH"
echo "  size:   $DMG_SIZE bytes"
echo "  sha256: $DMG_SHA256"
