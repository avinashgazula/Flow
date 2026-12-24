#!/bin/bash
# Opens Marquee's test copy on the owner's real account, on any simulator, with nothing to type.
#
#   scripts/test-account.sh save              ask for the account number once and keep it in this Mac's keychain
#   scripts/test-account.sh server <host>     the account server it belongs to
#   scripts/test-account.sh status            what is saved, without showing it
#   scripts/test-account.sh run    [ios|ipad|tvos] [-- extra launch args]   build, install and open, logged in
#   scripts/test-account.sh launch [ios|ipad|tvos] [-- extra launch args]   the same without building
#   scripts/test-account.sh forget            remove the number from the keychain
#
# The test copy has a bundle id of its own, so it never replaces the installed app, and that id makes it read-only: it
# can't change watch history, settings or the account (see WriteGuard). The number is never printed, written to a file or
# passed as an argument. SIM_UDID picks a simulator, as in scripts/sim.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

service=${MARQUEE_TEST_SERVICE:-marquee-test-account}
bundle=com.example.flow.performance
saved() { security find-generic-password -a "$1" -s "$service" -w 2>/dev/null; }
# Through `security -i`, so the value isn't in the list of running programs.
keep() { printf 'add-generic-password -U -a %s -s %s -w %s\n' "$1" "$service" "$2" | security -i >/dev/null; }

command=${1:-help}; shift || true
case "$command" in
  save)
    # `save -` reads it from a pipe instead of asking.
    if [ "${1:-}" != - ]; then
      typed=$(osascript -e 'activate' -e 'text returned of (display dialog "Marquee account number for testing. It stays in this Mac’s keychain." default answer "" with hidden answer with title "Marquee")') || exit 1
    else
      read -r typed
    fi
    number=$(printf %s "$typed" | tr -cd 0-9)
    [ ${#number} -eq 16 ] || { echo "That isn't 16 digits, so nothing was saved." >&2; exit 1; }
    keep number "$number"
    echo "Saved. The test copy logs in with it by itself from now on." ;;
  server)
    host=${1:?usage: scripts/test-account.sh server <host>}
    [[ $host =~ ^[A-Za-z0-9.:/-]+$ ]] || { echo "That isn't a server address." >&2; exit 1; }
    keep server "$host"; echo "Saved." ;;
  status)
    for what in number server; do if saved $what >/dev/null; then echo "$what: saved"; else echo "$what: missing"; fi; done ;;
  forget)
    security delete-generic-password -a number -s "$service" >/dev/null 2>&1 && echo "Removed." || echo "There was none." ;;
  run|launch)
    SIMCTL_CHILD_FLOW_TEST_ACCOUNT=$(saved number) || { echo "No number is saved: run scripts/test-account.sh save" >&2; exit 1; }
    SIMCTL_CHILD_FLOW_TEST_ACCOUNT_SERVER=$(saved server) || { echo "No server is saved: run scripts/test-account.sh server <host>" >&2; exit 1; }
    export SIMCTL_CHILD_FLOW_TEST_ACCOUNT SIMCTL_CHILD_FLOW_TEST_ACCOUNT_SERVER
    platform=ios
    case "${1:-}" in ios|ipad|tvos) platform=$1; shift ;; esac
    [ "${1:-}" = -- ] && shift
    FLOW_BUNDLE_ID=$bundle FLOW_DERIVED=build/dd-real scripts/sim.sh "$command" "$platform" --real -- -FlowReadOnly YES "$@" ;;
  *) sed -n '2,15p' "$0" ;;
esac
