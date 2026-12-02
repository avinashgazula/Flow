#!/usr/bin/env bash
set -euo pipefail
app="${1:?Usage: scripts/verify-store-bundle.sh /path/to/Marquee.app}"
if [ -f "$app/Contents/Info.plist" ]; then
  plist="$app/Contents/Info.plist"
  resources="$app/Contents/Resources"
  executables="$app/Contents/MacOS"
else
  plist="$app/Info.plist"
  resources="$app"
  executables="$app"
fi

test -x "$executables/Marquee"
plutil -lint "$resources/PrivacyInfo.xcprivacy"
python3 - "$plist" <<'PY'
import plistlib
import sys
from pathlib import Path

info = plistlib.loads(Path(sys.argv[1]).read_bytes())
if info["CFBundleDisplayName"] != "Marquee":
    sys.exit("Expected the Marquee display name.")
if info.get("NSAppTransportSecurity") != {"NSAllowsLocalNetworking": True}:
    sys.exit("The Store app must use the local networking exception.")
PY

# Debug builds can place nearly all app code in Marquee.debug.dylib.
for file in "$executables/Marquee" "$executables/Marquee.debug.dylib"; do
  if [ -f "$file" ] && (set +o pipefail; strings "$file" | grep -qE 'Install Add-on|Stremio-compatible add-on|AVURLAssetHTTPHeaderFieldsKey'); then
    echo "The Store executable contains excluded add-on UI or an unsupported AVFoundation option." >&2
    exit 1
  fi
done
