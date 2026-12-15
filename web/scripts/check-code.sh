#!/bin/sh
# fallow's three reports on the website's code: unused code, import cycles and duplication. Every report runs even when an
# earlier one fails, each one's result is printed, and the exit status is the worst of them, so a tool that crashes can't
# hide behind a later one that passed.
worst=0
summary=""
for report in dead-code architecture dupes; do
  npx -y fallow@3.58.0 "$report"
  status=$?
  summary="$summary
  $report: exit $status"
  [ "$status" -gt "$worst" ] && worst=$status
done
printf '\nfallow results:%s\n' "$summary"
exit "$worst"
