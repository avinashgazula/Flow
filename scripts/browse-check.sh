#!/bin/bash
# Times browsing in the simulator: launch, scrolling, opening titles, tabs, typing a search and a long list (Flow/App/BrowseCheck.swift).
#
#   scripts/browse-check.sh <simulator-udid> <Marquee.app> [<another Marquee.app>]
#
# With two apps they take turns, so what else the Mac is doing falls on both alike. FLOW_CHECK_RUNS launches of each (3),
# FLOW_CHECK_ROUNDS of every step in one launch (3), FLOW_CHECK_ONLY=home,detail for some of the steps; `launch` is always
# there. FLOW_CHECK_AGE=1 makes what was kept from the launch before a day old, as when the app is opened the next morning;
# FLOW_CHECK_DELAY=250 makes the network a phone's, that many milliseconds slower. The numbers are medians, with the lowest and highest. Build with SWIFT_OPTIMIZATION_LEVEL=-O: a Debug build's own code
# is many times slower than what people run. The simulator runs on the Mac's processor, so compare two builds with it, and don't
# read a phone's speed from it.
set -euo pipefail
udid=${1:?a simulator}; shift
[ $# -ge 1 ] || { echo "Which app?" >&2; exit 2; }
out=$(mktemp -d)
xcrun simctl bootstatus "$udid" -b >/dev/null
bundle=""
# Every copy kept in the app's cache of answers, as if stored so many days ago.
age() {
  [ -n "${FLOW_CHECK_AGE:-}" ] || return 0
  local then folder
  then=$(date -u -v-"${FLOW_CHECK_AGE}"d +%Y-%m-%dT%H:%M:%S.000Z)
  folder=$(xcrun simctl get_app_container "$udid" "$bundle" data)/Library/Caches/FlowTestServerResponses
  [ ! -d "$folder" ] || find "$folder" -type f -exec sed -i '' -E "s/\"storedAt\":\"[^\"]+\"/\"storedAt\":\"$then\"/" {} +
}
for run in $(seq 1 "${FLOW_CHECK_RUNS:-3}"); do
  n=0
  for app in "$@"; do
    n=$((n + 1))
    bundle=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$app/Info.plist")
    xcrun simctl install "$udid" "$app"
    log="$out/$n-$run.log"; : > "$log"
    age
    SIMCTL_CHILD_FLOW_CHECK_FILE="$log" SIMCTL_CHILD_FLOW_CHECK_ONLY="${FLOW_CHECK_ONLY:-}" SIMCTL_CHILD_FLOW_CHECK_ROUNDS="${FLOW_CHECK_ROUNDS:-}" \
      xcrun simctl launch --terminate-running-process "$udid" "$bundle" -FlowTestServer YES -FlowBrowseCheck YES -FlowNoRotation YES -FlowNetworkDelay "${FLOW_CHECK_DELAY:-0}" >/dev/null
    for _ in $(seq 1 600); do grep -q '^DONE' "$log" && break; sleep 0.5; done
    grep '^PROBLEM' "$log" || true
    grep -q '^DONE' "$log" || echo "Run $run of $app didn't finish." >&2
    xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
  done
done
python3 - "$out" $# <<'PYTHON'
import collections, pathlib, statistics, sys
folder, apps = pathlib.Path(sys.argv[1]), int(sys.argv[2])
data = collections.defaultdict(lambda: collections.defaultdict(list))
for app in range(1, apps + 1):
    for log in sorted(folder.glob(f"{app}-*.log")):
        for line in log.read_text().splitlines():
            if line.startswith("M "):
                _, name, *values = line.split()
                for value in values:
                    key, number = value.split("=")
                    data[(name, key)][app].append(float(number))
print("| Step | Measure | " + " | ".join(["First app", "Second app"][:apps]) + " | n |")
print("|---|---|" + "---|" * apps + "---|")
wanted = {"started", "asked", "cpu_ms", "stutters", "worst_ms", "late", "leads", "first_picture", "lead_picture", "second_picture", "third_picture", "fourth_picture", "sixth_picture", "row_asked", "first_row", "main_cpu_ms"}
for (name, key), by in data.items():
    if key in wanted and any(any(v) for v in by.values()):
        cells = [f"{statistics.median(by[a]):.2f} ({min(by[a]):.2f}–{max(by[a]):.2f})" if by[a] else "" for a in range(1, apps + 1)]
        print(f"| {name} | {key} | " + " | ".join(cells) + f" | {len(by[1])} |")
PYTHON
