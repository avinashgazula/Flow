#!/bin/bash
# Reads the diagnostics the apps have sent (docs/DIAGNOSTICS.md) and says what went wrong, most frequent first.
#
#   scripts/diagnostics.sh                 the last 7 days, summed up
#   scripts/diagnostics.sh --days 1 --build "1.0.0 (64)" --platform tvOS
#   scripts/diagnostics.sh --raw           every event, one JSON object a line
#   scripts/diagnostics.sh --local         a Worker run with `wrangler dev`, for testing
#
# Needs web/proxy/wrangler.toml and a signed-in wrangler: only the owner of the Worker can read reports. Function names come from
# the symbols scripts/local-release.sh keeps in ~/Library/Application Support/Marquee Symbols; SYMBOLS adds another folder.
set -euo pipefail
cd "$(dirname "$0")/../web/proxy"
days=7 where=--remote pass=()
while [ $# -gt 0 ]; do
  case "$1" in
    --days) days=$2; shift 2 ;;
    --local) where=--local; shift ;;
    --raw) pass+=(--raw); shift ;;
    --build|--platform) pass+=("$1" "$2"); shift 2 ;;
    *) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
  esac
done
[[ "$days" =~ ^[0-9]+$ ]] || { echo "--days takes a number" >&2; exit 2; }
since=$(( ($(date +%s) - days * 86400) * 1000 ))
out=$(mktemp)
trap 'rm -f "$out"' EXIT
npx --yes wrangler d1 execute "${D1_NAME:-flow-accounts}" "$where" --json --command "SELECT received, install, platform, build, body FROM reports WHERE received >= $since ORDER BY id" > "$out" \
  || { cat "$out" >&2; exit 1; }
python3 ../../scripts/diagnostics.py "$out" ${pass[@]+"${pass[@]}"}
