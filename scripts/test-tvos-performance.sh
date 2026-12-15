#!/bin/bash
# Exercise the physical-device runner with synthetic console output and no hardware.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/xcrun" <<'MOCK'
#!/bin/bash
set -eu
if [[ "$2" == list ]]; then
  [[ "${FAIL_DISCOVERY:-0}" == 0 ]] || exit 1
  echo 'Test Apple TV TEST-ID connected physical'
  exit 0
fi
[[ "$2 $3 $4" == 'device process launch' ]]
[[ "$DEVICECTL_CHILD_FLOW_CHECK_COLD_START" == "$EXPECTED_COLD" ]]
cat "$OUTPUT"
MOCK
chmod +x "$tmp/xcrun"
export PATH="$tmp:$PATH" FLOW_PERF_BUNDLE_ID=example.test FLOW_PERF_REPORT="$tmp/report"
export OUTPUT="$tmp/output" EXPECTED_COLD=0
echo 'https://example.invalid/test' > "$tmp/input"
run() { bash scripts/tvos-performance.sh TEST-ID "$tmp/input" 10 > "$tmp/log" 2>&1; }
reject() { if run; then echo "Unexpected pass: $1" >&2; exit 1; fi; }
result='FLOWCHECK RESULT 4 passed, 0 failed'
first='FLOWCHECK   PASS  format fixture 1 advances at normal speed — 10.00 s in 10 s'
second='FLOWCHECK   PASS  format fixture 2 advances at normal speed — 10.00 s in 10 s'
echo 'FLOWCHECK RESULT 0 passed, 0 failed' > "$OUTPUT"
reject empty
printf '%s\n' 'FLOWCHECK   PASS  AVI with an MKV extension advances at normal speed' "$result" > "$OUTPUT"
reject warmup
printf '%s\n' "$first" "$result" > "$OUTPUT"
run
export FLOW_PERF_COLD_START=1 EXPECTED_COLD=1
run
export FLOW_PERF_MATRIX=1
echo '[{"url":"https://example.invalid/1"},{"url":"https://example.invalid/2"}]' > "$tmp/input"
printf '%s\n' "$first" "$first" "$result" > "$OUTPUT"
reject duplicate
printf '%s\n' "$first" "$second" "$result" > "$OUTPUT"
run
echo 'FLOWCHECK RESULT 3 passed, 1 failed' >> "$OUTPUT"
reject failure
export FAIL_DISCOVERY=1
reject discovery
grep -q 'could not list devices' "$tmp/log"
echo 'Apple TV performance runner tests passed.'
