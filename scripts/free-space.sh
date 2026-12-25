#!/bin/bash
# Frees the disk and memory that building and testing Marquee take. Everything it removes is made again by the next build.
#
# Usage: scripts/free-space.sh [--if-below GB]     --if-below does nothing while that much is free.
#
# A full set of builds is over 20 GB. Anything a running build or test is using is left alone, and so are the downloaded packages
# (build/spm-cache), dist/ and every simulator that isn't one of this project's own, which are named mq-….
set -uo pipefail
cd "$(dirname "$0")/.."

free_gb() { df -g . | awk 'NR == 2 { print $4 }'; }

if [ "${1:-}" = "--if-below" ]; then
  least="${2:?--if-below needs a number of gigabytes}"
  [ "$(free_gb)" -ge "$least" ] && exit 0
fi

before=$(free_gb)
# What is running, looked up once: a folder named on a build's or a simulator app's command line is in use.
running=$(ps -axo command= | grep -E "xcodebuild|xctest|swift-build|Marquee" | grep -v grep || true)

for folder in build/dd build/dd-* build/ui-tests build/ui-tests-*.xcresult build/local-release/dd; do
  [ -e "$folder" ] || continue
  # The Mac app runs from the folder it was built in; the simulators keep copies of their own.
  if grep -qE "${folder}(/| |\$)" <<< "$running"; then
    echo "In use, kept: $folder"
  else
    rm -rf "$folder"
  fi
done

if ! grep -qE "xcodebuild|xctest" <<< "$running"; then
  xcrun simctl list devices booted 2>/dev/null | grep -E "^ *mq-" | grep -oE "[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}" |
    while read -r simulator; do xcrun simctl shutdown "$simulator"; done
fi

echo "Free space: ${before} GB before, $(free_gb) GB now."
