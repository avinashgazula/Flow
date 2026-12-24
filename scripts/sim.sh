#!/bin/bash
# Builds, launches and drives Marquee in the iOS, iPadOS and tvOS simulators (and on the Mac), for
# developing and testing by hand or with Claude Code. See CLAUDE.md and docs/TEST_PLAN.md.
#
#   scripts/sim.sh devices                    simulators this script would pick, per platform
#   scripts/sim.sh run  [ios|ipad|tvos] [--real] [-- extra launch args]
#                                             build, install, launch (Jellyfin's public demo server unless --real)
#   scripts/sim.sh launch [platform] [--real] relaunch without building
#   scripts/sim.sh shot [platform] <name>     screenshot to shots/local/<platform>/<name>.png
#   scripts/sim.sh open <url> [platform]      open a flow:// link (flow://title/movie/10331, flow://search?q=dead)
#   scripts/sim.sh logs [platform]            stream the app's log
#   scripts/sim.sh reset [platform]           uninstall, for a fresh first launch
#   scripts/sim.sh tour [ios|ipad|tvos|macos] the full screenshot tour, as CI runs it, into shots/tour/<platform>
#   scripts/sim.sh mac  [--real]              build and run the Mac app
#
# Platform defaults to ios. Set SIM_UDID to use a particular simulator, FLOW_SIM_OS (a major version such as 26) to
# pick from that runtime only, and SIM_NO_LAUNCH=1 to build and install without launching (scripts/player-check.sh).
# FLOW_APP_STORE=YES builds the App Store flavour (no stream add-ons or release-scene wording; see Distribution.swift),
# in its own build folder so switching flavours doesn't rebuild everything.
set -euo pipefail
cd "$(dirname "$0")/.."

FLOW_APP_STORE=${FLOW_APP_STORE:-NO}
DERIVED=${FLOW_DERIVED:-build/dd}
store_config=()
# scripts/test-account.sh builds under a bundle id of its own.
[ -n "${FLOW_BUNDLE_ID:-}" ] && store_config=("FLOW_BUNDLE_ID=$FLOW_BUNDLE_ID")
if [ "$FLOW_APP_STORE" = YES ]; then
  DERIVED=build/dd-appstore
  scripts/prepare-store-build.sh || exit 1
  store_config+=(-xcconfig Config/AppStore.xcconfig)
fi
command=${1:-help}; shift || true

platform=ios
case "${1:-}" in ios|ipad|tvos|macos) platform=$1; shift ;; esac

real=false
extra=()
# The platform can also come later (`shot home ipad`, `open <url> ipad`), but not after `--`.
while [ $# -gt 0 ]; do
  case "$1" in
    ios|ipad|tvos|macos) platform=$1 ;;
    --real) real=true ;;
    --) shift; extra=("$@"); break ;;
    *) extra+=("$1") ;;
  esac
  shift
done

scheme() { [ "$platform" = tvos ] && echo Marquee-tvOS || echo Marquee-iOS; }
products() { [ "$platform" = tvos ] && echo Debug-appletvsimulator || echo Debug-iphonesimulator; }
app_path() { echo "$DERIVED/Build/Products/$(products)/Marquee.app"; }

# The newest runtime's best match, preferring one that's already booted.
pick_device() {
  [ -n "${SIM_UDID:-}" ] && { echo "$SIM_UDID"; return; }
  xcrun simctl list devices available -j | python3 -c '
import json, os, re, sys
platform = sys.argv[1]
only = sys.argv[2] if len(sys.argv) > 2 else ""
family = "tvOS" if platform == "tvos" else "iOS"
names = {"ios": ["iPhone 17 Pro", "iPhone 18 Pro", "iPhone 16 Pro", "iPhone 1", "iPhone"],
         "ipad": ["iPad Pro 13", "iPad Pro", "iPad"],
         "tvos": ["Apple TV 4K", "Apple TV"]}[platform]
def version(rt):
    m = re.search(r"\.(?:iOS|tvOS)-(\d+)-(\d+)", rt)
    return (int(m.group(1)), int(m.group(2))) if m else (0, 0)
runtimes = sorted((rt for rt in json.load(sys.stdin)["devices"].items() if f".{family}-" in rt[0] and (not only or version(rt[0])[0] == int(only))), key=lambda r: version(r[0]), reverse=True)
for _, devices in runtimes:
    for name in names:
        matches = [d for d in devices if d["name"].startswith(name) and (platform != "ios" or not d["name"].startswith("iPad"))]
        booted = [d for d in matches if d["state"] == "Booted"]
        if booted or matches:
            print((booted or matches)[0]["udid"]); sys.exit(0)
' "$platform" "${FLOW_SIM_OS:-}"
}

boot() {
  udid=$(pick_device)
  [ -z "$udid" ] && { echo "No $platform simulator found. Add one in Xcode → Window → Devices and Simulators." >&2; exit 1; }
  xcrun simctl boot "$udid" 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b >/dev/null
  # A CI runner has no one to look at the Simulator window.
  [ -n "${CI:-}" ] || open -a Simulator --args -CurrentDeviceUDID "$udid" 2>/dev/null || true
  xcrun simctl ui "$udid" appearance dark 2>/dev/null || true
  if [ "$platform" != tvos ]; then
    xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 2>/dev/null || true
  fi
}

# Always when xcodegen is there: it takes about a second, the output is deterministic, and a committed project that
# lags the sources (new files, a changed project.yml) otherwise breaks the build on a Mac while CI, which regenerates, passes.
regenerate_if_needed() {
  if command -v xcodegen >/dev/null; then
    xcodegen generate --quiet
  elif [ project.yml -nt Marquee.xcodeproj/project.pbxproj ] || [ -n "$(git ls-files --others --exclude-standard -- 'Flow/*.swift' 'Widgets/*.swift' 'TopShelf/*.swift' 2>/dev/null)" ]; then
    echo "warning: project.yml changed or there are new files; run 'brew install xcodegen && xcodegen generate'" >&2
  fi
}

build() {
  regenerate_if_needed
  local log=build/sim-build-$platform.log
  mkdir -p build
  echo "Building $(scheme) for ${udid}…"
  if ! xcodebuild build -project Marquee.xcodeproj -scheme "$(scheme)" -destination "id=$udid" -derivedDataPath "$DERIVED" \
       CODE_SIGNING_ALLOWED=NO ${store_config[@]+"${store_config[@]}"} > "$log" 2>&1; then
    grep -E "error:" "$log" | sed -E 's#^.*/Flow/##' | sort -u | head -60
    echo "Build failed; full log in $log" >&2
    exit 1
  fi
  grep -E "warning:" "$log" | grep -v "appintentsmetadataprocessor" | sed -E 's#^.*/Flow/##' | sort -u | head -20 || true
}

bundle_id() {
  /usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$(app_path)/Info.plist" 2>/dev/null \
    || grep -E '^FLOW_BUNDLE_ID' Config/Flow.xcconfig | awk '{print $3}'
}

launch() {
  [ -n "${SIM_NO_LAUNCH:-}" ] && return 0
  # Without --real the app opens a library of its own, signed in to Jellyfin's public demo server.
  local test=YES
  $real && test=NO
  xcrun simctl launch --terminate-running-process "$udid" "$(bundle_id)" -FlowTestServer "$test" ${extra[@]+"${extra[@]}"} >/dev/null
  echo "Launched on $platform ($udid)$($real || echo ' on the public demo server')."
}

case "$command" in
  devices)
    for p in ios ipad tvos; do platform=$p; printf "%-5s %s\n" "$p" "$(pick_device)"; done ;;
  run)
    [ "$platform" = macos ] && exec "$0" mac ${extra[@]+"${extra[@]}"}
    boot; build
    xcrun simctl install "$udid" "$(app_path)"
    launch ;;
  launch)
    boot; launch ;;
  shot)
    name=${extra[0]:-$(date +%H%M%S)}
    out=shots/local/$platform
    mkdir -p "$out"
    if [ "$platform" = macos ]; then
      screencapture -x "$out/$name.png"
    else
      udid=$(pick_device)
      xcrun simctl io "$udid" screenshot --type=png "$out/$name.png" >/dev/null 2>&1
    fi
    echo "$out/$name.png" ;;
  open)
    url=${extra[0]:?usage: scripts/sim.sh open <url> [platform]}
    udid=$(pick_device)
    xcrun simctl openurl "$udid" "$url" ;;
  logs)
    udid=$(pick_device)
    xcrun simctl spawn "$udid" log stream --level debug --style compact --predicate 'process == "Marquee"' ;;
  reset)
    udid=$(pick_device)
    xcrun simctl terminate "$udid" "$(bundle_id)" 2>/dev/null || true
    xcrun simctl uninstall "$udid" "$(bundle_id)" && echo "Uninstalled from $platform ($udid)." ;;
  tour)
    regenerate_if_needed
    exec scripts/screenshot-tour.sh "$platform" "shots/tour/$platform" ;;
  mac)
    regenerate_if_needed
    mkdir -p build
    xcodebuild build -project Marquee.xcodeproj -scheme Marquee-macOS -destination 'platform=macOS' -derivedDataPath "$DERIVED" \
      CODE_SIGNING_ALLOWED=NO ${store_config[@]+"${store_config[@]}"} > build/sim-build-macos.log 2>&1 \
      || { grep -E "error:" build/sim-build-macos.log | sed -E 's#^.*/Flow/##' | sort -u | head -60; exit 1; }
    [ -n "${SIM_NO_LAUNCH:-}" ] && exit 0
    executable="$PWD/$DERIVED/Build/Products/Debug/Marquee.app/Contents/MacOS/Marquee"
    while read -r pid command_path; do
      if [ "$command_path" = "$executable" ]; then kill "$pid" 2>/dev/null || true; fi
    done < <(ps -axo pid=,comm=)
    test=YES; $real && test=NO
    open "$DERIVED/Build/Products/Debug/Marquee.app" --args -FlowTestServer "$test" ${extra[@]+"${extra[@]}"}
    echo "Launched the Mac app$($real || echo ' on the public demo server')." ;;
  *)
    sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//' ;;
esac
