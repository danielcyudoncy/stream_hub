#!/usr/bin/env bash
set -euo pipefail

# Keeps pubspec.yaml, lib/core/constants/app_constants.dart,
# web/releases/version.json, and firebase_remote_config_template.json in sync
# with web/releases/stream_hub.apk, and optionally deploys Hosting + Remote Config.
#
# Usage:
#   ./tools/publish_release.sh            # sync files only
#   ./tools/publish_release.sh --deploy   # sync files and deploy to Firebase

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APK_PATH="$ROOT_DIR/web/releases/stream_hub.apk"
PUBSPEC_PATH="$ROOT_DIR/pubspec.yaml"
CONSTANTS_PATH="$ROOT_DIR/lib/core/constants/app_constants.dart"
VERSION_JSON_PATH="$ROOT_DIR/web/releases/version.json"
RC_TEMPLATE_PATH="$ROOT_DIR/firebase_remote_config_template.json"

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

echo "Syncing release metadata:"
echo "  version: $VERSION_NAME (build $BUILD_NUMBER)"
echo "  apkSize: $APK_SIZE bytes"
echo "  sha256:  $APK_SHA256"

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
pathlib.Path("$VERSION_JSON_PATH").write_text(json.dumps(version_json, indent=2) + "\n")
PY

echo "Synced AppConstants, firebase_remote_config_template.json, and web/releases/version.json."

if [[ "${1:-}" == "--deploy" ]]; then
  echo "Deploying Firebase Hosting, Remote Config, and Functions..."
  firebase deploy --only hosting,remoteconfig,functions:onAppUpdateConfigPublished --project stream-hub-fecfa --non-interactive
else
  echo "Run with --deploy to publish to Firebase."
fi
