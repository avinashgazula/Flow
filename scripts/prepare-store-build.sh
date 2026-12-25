#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Keep the sideloaded build's network behavior. The Store build uses HTTPS
# for remote hosts and enables the OS exception for local library servers.
python3 - <<'PY'
from pathlib import Path
import plistlib

output = Path("build/store-config")
output.mkdir(parents=True, exist_ok=True)
for platform in ("iOS", "tvOS", "macOS"):
    name = f"Info-{platform}.plist"
    info = plistlib.loads((Path("Flow/Resources") / name).read_bytes())
    info["NSAppTransportSecurity"] = {"NSAllowsLocalNetworking": True}
    # The App Store updates this build, so it has no business asking after the stores that install the other one.
    if "LSApplicationQueriesSchemes" in info:
        info["LSApplicationQueriesSchemes"] = [s for s in info["LSApplicationQueriesSchemes"] if s not in ("altstore-classic", "altstore", "sidestore", "flarestore")]
    (output / name).write_bytes(plistlib.dumps(info))
PY
