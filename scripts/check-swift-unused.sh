#!/bin/bash
# Optional FlowKit review with Periphery 3.8. Retain public APIs used by the apps.
# Check the warnings by hand, especially Decodable properties and platform-specific code.
set -euo pipefail
cd "$(dirname "$0")/../Packages/FlowKit"
if ! command -v periphery >/dev/null; then
  echo 'Install Periphery from https://github.com/peripheryapp/periphery to run this check.' >&2
  exit 1
fi
swift build --build-tests --enable-index-store
bin=$(swift build --show-bin-path)
# SwiftPM's Swift Build and legacy drivers put the index in different places.
for index in "$bin/../.." "$bin/index/store" .build/out; do
  if [[ -d "$index/v5/units" ]]; then
    exec periphery scan --retain-public --relative-results --disable-update-check --skip-build --index-store-path "$(cd "$index" && pwd -P)"
  fi
done
echo 'FlowKit built, but no Swift index store was found.' >&2
exit 1
