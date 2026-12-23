#!/bin/bash
# Sustained playback check on a paired physical Apple TV using a signed Debug app.
# Usage: FLOW_PERF_APP_PATH=/path/to/Marquee.app scripts/tvos-performance.sh <device-id> <url-file> [seconds]
# Or set FLOW_PERF_BUNDLE_ID to use an already installed Debug app.
# Set FLOW_PERF_MATRIX=1 to pass a private JSON fixture file from playback-format-fixtures.py or another source.
# Set FLOW_PERF_REQUIRE_DOLBY_VISION=1 for a single Dolby Vision MKV fixture.
# Set FLOW_PERF_SEEK_SECONDS to check playback after seeking within the fixture.
# Set FLOW_PERF_COLD_START=1 to clear playback check caches and skip the bundled AVI warmup.
# For cold comparisons launch once per stream, since a matrix shares one process.
# Set FLOW_PERF_TITLE to show the actual title during playback.
# Keep the stream URL in a private file so signed links and tokens stay out of the command line and report.
set -euo pipefail
cd "$(dirname "$0")/.."

device=${1:?Pass the physical Apple TV identifier from xcrun devicectl list devices}
input_file=${2:?Pass a file containing the playable stream URL or fixture matrix}
seconds=${3:-300}
[[ -f "$input_file" ]] || { echo 'Stream input file is missing.' >&2; exit 2; }
stream_url=
matrix=
count=1
minimum=10
if [[ "${FLOW_PERF_MATRIX:-0}" == 1 ]]; then
  matrix=$(cat "$input_file")
  if ! count=$(python3 -c 'import json, sys; rows = json.load(sys.stdin); assert isinstance(rows, list) and rows; print(len(rows))' <"$input_file" 2>/dev/null); then
    echo 'The matrix must be a nonempty JSON array.' >&2
    exit 2
  fi
  minimum=2
else
  stream_url=$(head -n 1 "$input_file")
  [[ "$stream_url" == http://* || "$stream_url" == https://* ]] || { echo 'The file must contain an HTTP(S) stream URL.' >&2; exit 2; }
fi
[[ "$seconds" =~ ^[0-9]+$ ]] && (( seconds >= minimum && seconds <= 600 )) || { echo "Use $minimum–600 seconds." >&2; exit 2; }
if [[ "${FLOW_PERF_REQUIRE_DOLBY_VISION:-0}" == 1 && "$count" != 1 ]]; then
  echo 'Run the Dolby Vision display check with one fixture.' >&2
  exit 2
fi
if ! devices=$(xcrun devicectl list devices); then
  echo 'Xcode could not list devices. Check CoreDeviceService before diagnosing pairing.' >&2
  exit 1
fi
if ! awk -v id="$device" 'index($0, id) && /Apple TV/ && $NF == "physical" { found = 1 } END { exit !found }' <<<"$devices"; then
  echo 'Pair the physical Apple TV with Xcode, then pass its device identifier.' >&2
  exit 2
fi
if [[ -n "${FLOW_PERF_APP_PATH:-}" ]]; then
  app=${FLOW_PERF_APP_PATH}
  [[ -d "$app" && -f "$app/Info.plist" ]] || { echo 'FLOW_PERF_APP_PATH must point to a built .app bundle.' >&2; exit 2; }
  codesign --verify "$app" || { echo 'Sign the Debug app for the paired Apple TV before testing.' >&2; exit 2; }
  bundle=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")
  xcrun devicectl device install app --device "$device" "$app"
else
  bundle=${FLOW_PERF_BUNDLE_ID:?Set FLOW_PERF_APP_PATH or FLOW_PERF_BUNDLE_ID}
fi

out=${FLOW_PERF_REPORT:-"$PWD/flow-tvos-performance.log"}
raw=$(mktemp)
trap 'rm -f "$raw"' EXIT
echo "Measuring $count stream(s) on physical Apple TV for $seconds seconds each."
set +e
DEVICECTL_CHILD_FLOW_CHECK_ONLY=formats \
DEVICECTL_CHILD_FLOW_CHECK_COLD_START="${FLOW_PERF_COLD_START:-0}" \
DEVICECTL_CHILD_FLOW_CHECK_FORMAT_URLS="$stream_url" \
DEVICECTL_CHILD_FLOW_CHECK_FORMAT_MATRIX="$matrix" \
DEVICECTL_CHILD_FLOW_CHECK_FORMAT_TITLES="${FLOW_PERF_TITLE:-}" \
DEVICECTL_CHILD_FLOW_CHECK_FORMAT_SECONDS="$seconds" \
DEVICECTL_CHILD_FLOW_CHECK_FORMAT_SEEK_SECONDS="${FLOW_PERF_SEEK_SECONDS:-}" \
DEVICECTL_CHILD_FLOW_CHECK_PERFORMANCE=1 \
DEVICECTL_CHILD_FLOW_CHECK_REQUIRE_PICTURE=1 \
DEVICECTL_CHILD_FLOW_PERF_DIAG=1 \
DEVICECTL_CHILD_FLOW_CHECK_EXIT=1 \
xcrun devicectl device process launch --console --terminate-existing --timeout "$((count * (seconds + 90) + 240))" \
  --device "$device" "$bundle" -- -FlowTestServer YES -FlowPlayerCheck YES >"$raw" 2>&1
launch_status=$?
set -e
grep -E 'FLOWCHECK .*(SOURCE|ROUTING|ROUTE|CADENCE|PASS|FAIL|RESULT)|FLOWPERF ' "$raw" \
  | sed -e 's/^.*FLOWCHECK /FLOWCHECK /' -e 's/^.*FLOWPERF /FLOWPERF /' >"$out" || true
# A successful bundled AVI or an empty run must not count for a requested stream.
if (( launch_status != 0 )) || ! awk -v expected="$count" '
  /^FLOWCHECK +PASS +format fixture [0-9]+ advances at normal speed/ { advanced[$5] = 1 }
  /^FLOWCHECK +RESULT / { ok = ($0 ~ /^FLOWCHECK +RESULT [1-9][0-9]* passed, 0 failed[[:space:]]*$/) }
  END {
    for (i = 1; i <= expected; i++) if (!(i in advanced)) exit 1
    exit !ok
  }
' "$out"; then
  if grep -Fq 'System is asleep - foreground app launch forbidden' "$raw"; then
    echo 'The Apple TV is asleep. Wake it to run the physical playback check.' >&2
    exit 1
  fi
  grep -E '^ERROR: .*CoreDeviceError|^ERROR: Command timeout' "$raw" >&2 || true
  echo 'Playback check did not complete cleanly. Inspect the device console and report.' >&2
  exit 1
fi
if [[ "${FLOW_PERF_REQUIRE_DOLBY_VISION:-0}" == 1 ]]; then
  # Audio can advance with zero frame drops while AVKit still displays a spinner.
  if ! grep -Eq 'FLOWPERF engine=MKV remux .*video=[^=]*Dolby Vision .*advance5s=[1-9][0-9]*\.[0-9]+ .*picture=ready' "$out" ||
     awk '/FLOWCHECK +ROUTING format fixture 1:/ { fixture=1 }
          fixture && /FLOWPERF remux opened .*compatible=yes|FLOWPERF engine=built-in/ { downgraded=1 }
          END { exit !downgraded }' "$out"; then
    echo "The fixture did not sustain native Dolby Vision playback. See $out." >&2
    exit 1
  fi
fi
cat "$out"
echo "Report saved to $out"
