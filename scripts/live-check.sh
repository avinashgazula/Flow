#!/bin/bash
# Marquee's own server code against real, public servers (Jellyfin's demo of the current release and of the next one).
# Run it before a release: the other tests use stand-ins, which accept whatever they are sent.
set -euo pipefail
cd "$(dirname "$0")/../Packages/FlowKit"
FLOW_LIVE=1 swift test --filter LiveServerTests
