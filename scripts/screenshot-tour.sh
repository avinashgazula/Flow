#!/bin/bash
# Builds Marquee for a simulator (or macOS), runs the screenshot tour and captures each step.
# Usage: scripts/screenshot-tour.sh ios|ipad|tvos|macos <output-dir>
# FLOW_TOUR_ARGS adds launch arguments (FLOW_TOUR_ARGS="-FlowKeepProfile YES");
# FLOW_APP_STORE=YES tours the App Store flavour; FLOW_TOUR_ONLY=home,sources runs just those steps; SIM_UDID picks the simulator.
set -euo pipefail
platform=$1
out=$2
store=${FLOW_APP_STORE:-NO}
dd=dd
store_config=()
if [ "$store" = YES ]; then
  dd=dd-appstore
  scripts/prepare-store-build.sh || exit 1
  store_config=(-xcconfig Config/AppStore.xcconfig)
fi
mkdir -p "$out"
bundle_id=$(grep -E '^FLOW_BUNDLE_ID' Config/Flow.xcconfig | awk '{print $3}')
tour_file="$PWD/tour-step-$platform"
rm -f "$tour_file" "$tour_file.ack" "$tour_file.png"

pick_device() { # $1 = name prefix, $2 = runtime prefix (e.g. iOS-26)
  xcrun simctl list devices available -j | python3 -c '
import json, sys
prefix, runtime = sys.argv[1], sys.argv[2]
data = json.load(sys.stdin)["devices"]
best = None
for rt, devices in sorted(data.items(), reverse=True):
    if runtime not in rt: continue
    for d in devices:
        if d["name"].startswith(prefix):
            best = best or d["udid"]
print(best or "")' "$1" "$2"
}

capture_loop() { # $1 = capture command template (uses $file)
  local last="" deadline=$((SECONDS + 600))
  while [ $SECONDS -lt $deadline ]; do
    local step
    step=$(cat "$tour_file" 2>/dev/null || true)
    if [ "$step" = "done" ]; then break; fi
    if [ -n "$step" ] && [ "$step" != "$last" ]; then
      last=$step
      sleep 3.5
      local idx=${step%%:*} name=${step#*:}
      local file
      file=$(printf "%s/%02d-%s.png" "$out" "$idx" "$name")
      # A capture that hangs (seen with screencapture on a macOS 27 runner) is given up on after 30 seconds, so one
      # missing picture doesn't cost the whole tour.
      ( eval "$1" ) &
      local capture=$!
      ( sleep 30; pkill -P $capture; kill $capture ) > /dev/null 2>&1 &
      local watchdog=$!
      wait $capture || true
      pkill -P $watchdog > /dev/null 2>&1 || true
      kill $watchdog > /dev/null 2>&1 || true
      echo "$idx" > "$tour_file.ack"
      echo "captured $file"
    fi
    sleep 0.5
  done
}

# A committed project that lags the sources would break the build on a Mac; regenerating takes about a second.
command -v xcodegen > /dev/null && xcodegen generate --quiet

if [ "$platform" = "macos" ]; then
  xcodebuild build -project Marquee.xcodeproj -scheme Marquee-macOS -destination 'platform=macOS' -derivedDataPath "$dd" \
    CODE_SIGNING_ALLOWED=NO ${store_config[@]+"${store_config[@]}"} > build-shots.log 2>&1 || { grep -E "error:" build-shots.log | head -40; exit 1; }
  FLOW_TOUR_ONLY="${FLOW_TOUR_ONLY:-}" FLOW_TOUR_FILE="$tour_file" FLOW_TOUR_DWELL=5 "$dd"/Build/Products/Debug/Marquee.app/Contents/MacOS/Marquee -FlowTestServer YES -FlowTour YES -ApplePersistenceIgnoreState YES &
  app_pid=$!
  sleep 6
  osascript -e 'tell application "System Events" to set frontmost of (first process whose unix id is '"$app_pid"') to true' || true
  # Without permission to record the screen, the picture the app drew of its own window stands in.
  capture_loop 'screencapture -x "$file" 2>/dev/null; [ -s "$file" ] || cp "$tour_file.png" "$file"'
  cp "$tour_file.log" "$out/tour.log" 2>/dev/null || true
  kill $app_pid || true
  exit 0
fi

os=${FLOW_SIM_OS:-26}   # the simulator runtime's major version; the Xcode 27 image sets 27
udid=${SIM_UDID:-}      # names a simulator directly; otherwise one is picked by name below
if [ -n "$udid" ]; then
  case $platform in ios|ipad) scheme=Marquee-iOS; products=Debug-iphonesimulator;; *) scheme=Marquee-tvOS; products=Debug-appletvsimulator;; esac
elif [ "$platform" = "ios" ]; then
  # "iPhone 1" keeps the fallback on a numbered model: a two-screen iPhone can't be photographed without naming a display.
  udid=""
  for name in "iPhone 17 Pro" "iPhone 18 Pro" "iPhone 1" "iPhone"; do
    udid=$(pick_device "$name" "iOS-$os"); [ -n "$udid" ] && break
  done
  scheme=Marquee-iOS; products=Debug-iphonesimulator
elif [ "$platform" = "ipad" ]; then
  udid=$(pick_device "iPad Pro 13" "iOS-$os"); [ -z "$udid" ] && udid=$(pick_device "iPad" "iOS-$os")
  scheme=Marquee-iOS; products=Debug-iphonesimulator
else
  udid=$(pick_device "Apple TV 4K" "tvOS-$os"); [ -z "$udid" ] && udid=$(pick_device "Apple TV" "tvOS")
  scheme=Marquee-tvOS; products=Debug-appletvsimulator
fi
echo "Using simulator $udid"
xcrun simctl boot "$udid" || true
xcrun simctl bootstatus "$udid" -b
xcodebuild build -project Marquee.xcodeproj -scheme "$scheme" -destination "id=$udid" -derivedDataPath "$dd" \
  CODE_SIGNING_ALLOWED=NO ${store_config[@]+"${store_config[@]}"} > build-shots.log 2>&1 || { grep -E "error:" build-shots.log | head -40; exit 1; }
xcrun simctl ui "$udid" appearance dark || true
if [ "$platform" != "tvos" ]; then
  xcrun simctl status_bar "$udid" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
fi
xcrun simctl install "$udid" "$dd/Build/Products/$products/Marquee.app"
# A local Config/Secrets.xcconfig can override the bundle identifier, so read the one that was built.
bundle_id=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$dd/Build/Products/$products/Marquee.app/Info.plist" 2>/dev/null || echo "$bundle_id")
SIMCTL_CHILD_FLOW_TOUR_FILE="$tour_file" SIMCTL_CHILD_FLOW_TOUR_DWELL=5 SIMCTL_CHILD_FLOW_TOUR_ONLY="${FLOW_TOUR_ONLY:-}" \
  xcrun simctl launch "$udid" "$bundle_id" -FlowTestServer YES -FlowTour YES ${FLOW_TOUR_ARGS:-}
capture_loop 'xcrun simctl io "$udid" screenshot "$file"'
# A tour that never finished means the app hung or crashed: keep what says where, next to the screenshots.
if [ "$(cat "$tour_file" 2>/dev/null || true)" != "done" ]; then
  app_pid=$(pgrep -f "$udid.*/Marquee.app/Flow" | head -1 || true)
  [ -n "$app_pid" ] && sample "$app_pid" 5 -file "$out/hang-sample.txt" || true
  cp "$HOME"/Library/Logs/DiagnosticReports/Marquee* "$HOME"/Library/Logs/DiagnosticReports/Flow* "$out/" 2>/dev/null || true
fi
cp "$tour_file.log" "$out/tour.log" 2>/dev/null || true
xcrun simctl terminate "$udid" "$bundle_id" || true
