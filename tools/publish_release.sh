#!/usr/bin/env bash
set -euo pipefail

# Keeps pubspec.yaml, lib/core/constants/app_constants.dart,
# web/releases/version.json, and firebase_remote_config_template.json in sync
# with web/releases/stream_hub.apk (and optional web/releases/StreamHubPro.dmg),
# and optionally deploys Hosting + Remote Config + Cloud Function.
#
# Usage:
#   ./tools/publish_release.sh                       # sync metadata only
#   ./tools/publish_release.sh --copy-apks           # copy built universal + split APKs, then sync
#   ./tools/publish_release.sh --deploy              # sync & deploy (Android APKs + existing DMG if present)
#   ./tools/publish_release.sh --with-macos          # rebuild DMG, then sync metadata
#   ./tools/publish_release.sh --with-macos --deploy # rebuild DMG, sync, & deploy everything

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLUTTER_APK_DIR="$ROOT_DIR/build/app/outputs/flutter-apk"
APK_PATH="$ROOT_DIR/web/releases/stream_hub.apk"
APK_ARM64_PATH="$ROOT_DIR/web/releases/stream_hub-arm64-v8a.apk"
APK_ARMEABI_PATH="$ROOT_DIR/web/releases/stream_hub-armeabi-v7a.apk"
APK_BASE_URL="https://stream-hub-fecfa.web.app/releases"
DMG_PATH="$ROOT_DIR/web/releases/StreamHubPro.dmg"
MACOS_DOWNLOAD_URL="https://stream-hub-fecfa.web.app/releases/StreamHubPro.dmg"
PUBSPEC_PATH="$ROOT_DIR/pubspec.yaml"
CONSTANTS_PATH="$ROOT_DIR/lib/core/constants/app_constants.dart"
VERSION_JSON_PATH="$ROOT_DIR/web/releases/version.json"
RC_TEMPLATE_PATH="$ROOT_DIR/firebase_remote_config_template.json"

DO_DEPLOY=false
WITH_MACOS=false
COPY_APKS=false
for arg in "$@"; do
  case "$arg" in
    --deploy) DO_DEPLOY=true ;;
    --with-macos) WITH_MACOS=true ;;
    --copy-apks) COPY_APKS=true ;;
    *)
      echo "Unknown option: $arg" >&2
      echo "Usage: $0 [--copy-apks] [--with-macos] [--deploy]" >&2
      exit 1
      ;;
  esac
done

if [[ "$COPY_APKS" == true ]]; then
  if [[ -f "$FLUTTER_APK_DIR/app-release.apk" ]]; then
    cp "$FLUTTER_APK_DIR/app-release.apk" "$APK_PATH"
    echo "Copied universal APK -> web/releases/stream_hub.apk"
  fi
  if [[ -f "$FLUTTER_APK_DIR/app-arm64-v8a-release.apk" ]]; then
    cp "$FLUTTER_APK_DIR/app-arm64-v8a-release.apk" "$APK_ARM64_PATH"
    echo "Copied arm64-v8a APK -> web/releases/stream_hub-arm64-v8a.apk"
  fi
  if [[ -f "$FLUTTER_APK_DIR/app-armeabi-v7a-release.apk" ]]; then
    cp "$FLUTTER_APK_DIR/app-armeabi-v7a-release.apk" "$APK_ARMEABI_PATH"
    echo "Copied armeabi-v7a APK -> web/releases/stream_hub-armeabi-v7a.apk"
  fi
fi

if [[ "$WITH_MACOS" == true ]]; then
  "$ROOT_DIR/tools/build_macos_dmg.sh" --build
fi

if [[ ! -f "$APK_PATH" ]]; then
  echo "ERROR: APK not found at $APK_PATH" >&2
  exit 1
fi

RAW_VERSION="$(grep -E '^version:' "$PUBSPEC_PATH" | head -n 1 | awk '{print $2}' | tr -d '[:space:]')"
VERSION_NAME="${RAW_VERSION%%+*}"
BUILD_NUMBER="${RAW_VERSION##*+}"

if [[ -z "$VERSION_NAME" || -z "$BUILD_NUMBER" || "$VERSION_NAME" == "$BUILD_NUMBER" ]]; then
  echo "ERROR: Could not parse version+build from $PUBSPEC_PATH (got '$RAW_VERSION')" >&2
  exit 1
fi

APK_SIZE="$(wc -c < "$APK_PATH" | tr -d '[:space:]')"
APK_SHA256="$(shasum -a 256 "$APK_PATH" | awk '{print $1}')"

APK_ARM64_SIZE="0"
APK_ARM64_SHA256=""
if [[ -f "$APK_ARM64_PATH" ]]; then
  APK_ARM64_SIZE="$(wc -c < "$APK_ARM64_PATH" | tr -d '[:space:]')"
  APK_ARM64_SHA256="$(shasum -a 256 "$APK_ARM64_PATH" | awk '{print $1}')"
fi

APK_ARMEABI_SIZE="0"
APK_ARMEABI_SHA256=""
if [[ -f "$APK_ARMEABI_PATH" ]]; then
  APK_ARMEABI_SIZE="$(wc -c < "$APK_ARMEABI_PATH" | tr -d '[:space:]')"
  APK_ARMEABI_SHA256="$(shasum -a 256 "$APK_ARMEABI_PATH" | awk '{print $1}')"
fi

DMG_SIZE="0"
if [[ -f "$DMG_PATH" ]]; then
  DMG_SIZE="$(wc -c < "$DMG_PATH" | tr -d '[:space:]')"
fi

echo "Syncing release metadata:"
echo "  version:       $VERSION_NAME (build $BUILD_NUMBER)"
echo "  universal apk: $APK_SIZE bytes ($APK_SHA256)"
if [[ "$APK_ARM64_SIZE" -gt 0 ]]; then
  echo "  arm64-v8a apk: $APK_ARM64_SIZE bytes ($APK_ARM64_SHA256)"
fi
if [[ "$APK_ARMEABI_SIZE" -gt 0 ]]; then
  echo "  armeabi-v7a:   $APK_ARMEABI_SIZE bytes ($APK_ARMEABI_SHA256)"
fi
if [[ "$DMG_SIZE" -gt 0 ]]; then
  echo "  dmgSize:       $DMG_SIZE bytes"
fi

# Update AppConstants fallback version/build
python3 - <<PY
import pathlib, re

path = pathlib.Path("$CONSTANTS_PATH")
text = path.read_text()
text = re.sub(r"(static const String appVersion = ')[^']*(';)", rf"\g<1>$VERSION_NAME\g<2>", text)
text = re.sub(r"(static const String appBuildNumber = ')[^']*(';)", rf"\g<1>$BUILD_NUMBER\g<2>", text)
path.write_text(text)
PY

# Update firebase_remote_config_template.json and web/releases/version.json
python3 - <<PY
import json, pathlib, re

rc_path = pathlib.Path("$RC_TEMPLATE_PATH")
rc = json.loads(rc_path.read_text())
params = rc.setdefault("parameters", {})

def set_param(key, value, desc, value_type):
    params[key] = {
        "defaultValue": {"value": str(value)},
        "description": desc,
        "valueType": value_type,
    }

set_param(
    "latest_version_code",
    "$BUILD_NUMBER",
    "The latest versionCode of the application (e.g. 1 corresponds to v1.0.0+1). Trigger update if > installed build number.",
    "NUMBER",
)
set_param(
    "latest_version_name",
    "$VERSION_NAME",
    "User-facing version string displayed in the update dialog (e.g. 1.0.0).",
    "STRING",
)
set_param(
    "apk_file_size",
    "$APK_SIZE",
    "Exact byte size of the release APK for dynamic UI display and download progress.",
    "NUMBER",
)
set_param(
    "apk_sha256",
    "$APK_SHA256",
    "SHA-256 hex digest of the release APK verified before installation.",
    "STRING",
)
if int("$DMG_SIZE") > 0:
    set_param(
        "macos_download_url",
        "$MACOS_DOWNLOAD_URL",
        "Direct download link to the macOS DMG installer hosted on Firebase Hosting.",
        "STRING",
    )
    set_param(
        "macos_file_size",
        "$DMG_SIZE",
        "Exact byte size of the macOS DMG installer for dynamic UI display.",
        "NUMBER",
    )
rc_path.write_text(json.dumps(rc, indent=2) + "\n")

apk_url = params["apk_download_url"]["defaultValue"]["value"]
min_supported = int(params.get("min_supported_version_code", {}).get("defaultValue", {}).get("value", "$BUILD_NUMBER"))
force_update = params.get("force_update", {}).get("defaultValue", {}).get("value", "false").lower() == "true"
raw_notes = params.get("release_notes", {}).get("defaultValue", {}).get("value", "")
notes = [re.sub(r"^[\s*\-•]+", "", line).strip() for line in raw_notes.splitlines()]
notes = [n for n in notes if n]

version_json = {
    "latest_version": "$VERSION_NAME",
    "build_number": int("$BUILD_NUMBER"),
    "min_supported_build": min_supported,
    "apk_url": apk_url,
    "force_update": force_update,
    "file_size": int("$APK_SIZE"),
    "sha256": "$APK_SHA256",
    "release_notes": notes,
}
if int("$APK_ARM64_SIZE") > 0:
    version_json["apk_arm64_v8a_url"] = "$APK_BASE_URL/stream_hub-arm64-v8a.apk"
    version_json["apk_arm64_v8a_file_size"] = int("$APK_ARM64_SIZE")
    version_json["apk_arm64_v8a_sha256"] = "$APK_ARM64_SHA256"
if int("$APK_ARMEABI_SIZE") > 0:
    version_json["apk_armeabi_v7a_url"] = "$APK_BASE_URL/stream_hub-armeabi-v7a.apk"
    version_json["apk_armeabi_v7a_file_size"] = int("$APK_ARMEABI_SIZE")
    version_json["apk_armeabi_v7a_sha256"] = "$APK_ARMEABI_SHA256"
if int("$DMG_SIZE") > 0:
    version_json["macos_download_url"] = "$MACOS_DOWNLOAD_URL"
    version_json["macos_file_size"] = int("$DMG_SIZE")

pathlib.Path("$VERSION_JSON_PATH").write_text(json.dumps(version_json, indent=2) + "\n")
PY

echo "Synced AppConstants, firebase_remote_config_template.json, and web/releases/version.json."

if [[ "$DO_DEPLOY" == true ]]; then
  echo "Deploying Firebase Hosting, Remote Config, and Functions..."
  firebase deploy --only hosting,remoteconfig,functions:onAppUpdateConfigPublished --project stream-hub-fecfa --non-interactive
else
  echo "Run with --deploy to publish to Firebase."
fi
