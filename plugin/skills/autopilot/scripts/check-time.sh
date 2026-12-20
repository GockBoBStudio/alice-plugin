#!/bin/bash
# check-time.sh records the duration of successful checks and warns about slowdowns. row-check.sh calls it after success.
# The baseline is the median of the five most recent passing checks of the same kind in this project (check or full check).
#   check-time.sh record <log file> <kind> <seconds> <row> [--target <seconds>]
# Append a TSV row with timestamp, kind, seconds and row ID. Compare with the baseline once it has at least three runs.
# Warn if the current run takes at least 1.5 times as long as the baseline and adds at least 60 seconds.
# With --target (the "check target" setting), also warn if the run exceeds the target.
# Warnings go to stdout, one per line. The main agent includes them in the submission and final reports (SKILL sections 3 and 6).
# Exit 0 after recording, or 2 for usage or write errors.
main() {
set -u
die() { echo "check-time: $*" >&2; exit 2; }
[ "${1:-}" = record ] || die "Usage: check-time.sh record <log file> <kind> <seconds> <row> [--target <seconds>]"
[ $# -ge 5 ] || die "Usage: check-time.sh record <log file> <kind> <seconds> <row> [--target <seconds>]"
f="$2"; kind="$3"; secs="$4"; row="$5"; shift 5; target=""
while [ $# -gt 0 ]; do
  case "$1" in --target) [ $# -ge 2 ] || die "--target requires a duration in seconds"; target="$2"; shift 2 ;; *) die "Unknown argument $1" ;; esac
done
case "$secs" in ''|*[!0-9]*) die "Seconds must be a nonnegative integer" ;; esac
case "$target" in ''|*[!0-9]*) [ -z "$target" ] || die "--target must be a positive integer in seconds" ;; esac
base=""
if [ -f "$f" ]; then
  base=$(awk -F'\t' -v k="$kind" '$2 == k { v[++n] = $3 } END {
      if (n < 3) exit; m = (n > 5) ? 5 : n
      for (i = 1; i <= m; i++) w[i] = v[n - m + i]
      for (i = 1; i <= m; i++) for (j = i + 1; j <= m; j++) if (w[j] < w[i]) { t = w[i]; w[i] = w[j]; w[j] = t }
      print (m % 2) ? w[(m + 1) / 2] : int((w[m / 2] + w[m / 2 + 1]) / 2) }' "$f")
fi
if [ -n "$base" ] && [ "$secs" -ge $(( base * 3 / 2 )) ] && [ $(( secs - base )) -ge 60 ]; then
  echo "Warning: Check duration increased ($kind): ${secs}s this run, ${base}s baseline (median of recent passes). Check whether row $row added slow tests, such as fixed waits or expensive integration tests, and record the result in the submission."
fi
if [ -n "$target" ] && [ "$secs" -gt "$target" ]; then
  echo "Warning: Check exceeded its time target ($kind): ${secs}s this run, ${target}s target (\"check target\"). Propose a row in the final report to reduce check time."
fi
mkdir -p "$(dirname "$f")" || die "Could not create $(dirname "$f")"
printf '%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$kind" "$secs" "$row" >> "$f" || die "Could not write to $f"
}
main "$@"; exit
