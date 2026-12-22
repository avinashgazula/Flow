#!/bin/bash
# Says whether a workflow already passed on this very code, so publishing doesn't wait for the same tests twice.
#
# Usage: scripts/ci-already-passed.sh <workflow file> <path>...      (in GitHub Actions, with GH_TOKEN and the history checked out)
#
# Every change is tested on its branch first and main then moves to it. The newest runs of the workflow that passed are
# compared with the commit being pushed: when nothing under the paths differs, those results are this commit's too.
# Only a push to main and a new release ask; anywhere else, and whenever GitHub can't say, the answer is no and the tests run.
set -uo pipefail
workflow=$1; shift
passed=false
if [ "${GITHUB_EVENT_NAME:-}" = release ] || { [ "${GITHUB_EVENT_NAME:-}" = push ] && [ "${GITHUB_REF:-}" = refs/heads/main ]; }; then
  # The runs of a push only: a nightly run or one started by hand can cover less or more than this.
  while read -r sha; do
    [ -n "$sha" ] && git cat-file -e "$sha^{commit}" 2>/dev/null || continue
    if git diff --quiet "$sha" HEAD -- "$@"; then passed=true; echo "Nothing these tests cover has changed since they passed on $sha."; break; fi
  done < <(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/$workflow/runs?event=push&status=success&per_page=20" --jq '.workflow_runs[].head_sha' 2>/dev/null)
fi
echo "passed=$passed" >> "${GITHUB_OUTPUT:-/dev/stdout}"
echo "Already passed on this code: $passed" >> "${GITHUB_STEP_SUMMARY:-/dev/stdout}"
