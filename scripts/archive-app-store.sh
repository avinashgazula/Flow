#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [ "$#" -ne 2 ]; then
  echo "Usage: scripts/archive-app-store.sh {ios|tvos|macos} BUILD_NUMBER" >&2
  exit 2
fi
case "$1" in
  ios) platform=iOS; destination='generic/platform=iOS' ;;
  tvos) platform=tvOS; destination='generic/platform=tvOS' ;;
  macos) platform=macOS; destination='generic/platform=macOS' ;;
  *) echo "Choose ios, tvos, or macos." >&2; exit 2 ;;
esac
build_number=$2
[[ "$build_number" =~ ^[1-9][0-9]*$ ]] || { echo "Use a positive App Store build number." >&2; exit 2; }
: "${MARQUEE_STORE_TEAM_ID:?Set the Apple Developer team ID}"
: "${MARQUEE_STORE_BUNDLE_ID:?Set the registered Marquee bundle ID}"
: "${MARQUEE_PRIVACY_POLICY_URL:?Set the public HTTPS privacy policy URL}"
[[ "$MARQUEE_STORE_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || { echo "Invalid Apple Developer team ID." >&2; exit 2; }
[[ "$MARQUEE_STORE_BUNDLE_ID" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ && "$MARQUEE_STORE_BUNDLE_ID" != com.example.* ]] ||
  { echo "Use a registered bundle ID outside com.example." >&2; exit 2; }
[[ "$MARQUEE_PRIVACY_POLICY_URL" =~ ^https://[^/[:space:]]+ ]] || { echo "Use an HTTPS privacy policy URL." >&2; exit 2; }
if ! security find-identity -v -p codesigning | grep 'Apple Distribution:' >/dev/null; then
  echo "Install an Apple Distribution signing identity with its private key in your Keychain." >&2
  exit 1
fi

scripts/prepare-store-build.sh
output="$PWD/build/app-store/$build_number/$platform"
mkdir -p "$output"
archive="$output/Marquee-$platform.xcarchive"
if [ -e "$archive" ] || [ -e "$output/export" ]; then
  echo "An archive or export exists for this build number. Choose a new build number." >&2
  exit 1
fi

xcodebuild archive -project Marquee.xcodeproj -scheme "Marquee-$platform" \
  -configuration Release -destination "$destination" -xcconfig Config/AppStore.xcconfig \
  -archivePath "$archive" \
  DEVELOPMENT_TEAM="$MARQUEE_STORE_TEAM_ID" FLOW_BUNDLE_ID="$MARQUEE_STORE_BUNDLE_ID" \
  FLOW_ACCOUNT_SERVER_HOST="${MARQUEE_ACCOUNT_SERVER_HOST:-}" MARQUEE_PRIVACY_POLICY_URL="$MARQUEE_PRIVACY_POLICY_URL" \
  CURRENT_PROJECT_VERSION="$build_number"

scripts/verify-store-bundle.sh "$archive/Products/Applications/Marquee.app"

export_options="$output/ExportOptions.plist"
python3 - "$export_options" "$MARQUEE_STORE_TEAM_ID" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "wb") as file:
    plistlib.dump({
        "method": "app-store-connect",
        "destination": "export",
        "signingStyle": "automatic",
        "teamID": sys.argv[2],
        "manageAppVersionAndBuildNumber": False,
    }, file)
PY
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$export_options" -exportPath "$output/export"
printf 'App Store distribution export: %s\n' "$output/export"
# The App Store shows the icon at 1024 pixels; the catalog's own are drawn for a phone, which never shows more than 192.
printf 'Icons for the store page: python3 scripts/render-icons.py --store, then archive again\n'
