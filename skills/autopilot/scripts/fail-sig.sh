#!/bin/bash
# Build failure signatures for the row-check.sh, verdict.sh and pr-row.sh circuit breakers.
# Stop when the same issue repeats, or when the consecutive failure cap is reached.
# Distinct failures below the cap can be investigated one at a time.
#
#   fail-sig.sh check <output file> emits sorted, deduplicated failure items:
#     test:<name> from Go "--- FAIL: T", pytest "FAILED a.py::t", TAP "not ok N - t" or Jest "● A › t".
#     at:<file>: <message> from "file:line[:column]: message", dropping line, column and numeric details.
#     tail:<hash> from the last 20 lines with numbers and whitespace normalized when no known format matches.
#   fail-sig.sh findings <verdict JSON> emits "<axis> <file>" for each blocking finding, without location line numbers.
#   fail-sig.sh comment <comment file> does the same for PR comments whose blocking cell is "예".
#   fail-sig.sh judge <signature file> <new items file> <consecutive failures>
#     Compare the previous signature with the new items and save the new signature.
#     same <shared item> means the same issue failed again (exit 12).
#     cap means the consecutive count reached ALICE_FAIL_CAP (default 5, exit 12).
#     new means a distinct issue or the first failure (exit 0).
# On the first failure always return new. Without items from either result, apply only the consecutive cap.
# A non-blocking verdict or empty log can therefore still count toward the cap.
# Exit 0 for new or successful extraction, 12 to stop, or 2 for usage errors.
main() {
set -u
die() { echo "fail-sig: $*" >&2; exit 2; }
[ $# -ge 2 ] || die "Usage: fail-sig.sh check|findings|comment <file> | judge <signature file> <new items file> <consecutive failures>"
strip_ansi() { sed -e $'s/\x1b\\[[0-9;]*[A-Za-z]//g' -e 's/\r$//'; }
case "$1" in
  check)
    [ -f "$2" ] || die "Output file $2 is missing"
    tmpf=$(mktemp "${TMPDIR:-/tmp}/fail-sig.XXXXXX") || die "Could not create a temporary file"
    trap 'rm -f "$tmpf"' EXIT
    strip_ansi < "$2" | awk '
      function norm(s) { gsub(/[0-9]+/, "#", s); gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
      /--- FAIL: / { s = $0; sub(/.*--- FAIL: /, "", s); sub(/ \(.*$/, "", s); print "test:" s; next }
      /^FAILED [^ ]+::/ { s = $2; print "test:" s; next }
      /^not ok [0-9]+/ { s = $0; sub(/^not ok [0-9]+ *-? */, "", s); sub(/ *#.*$/, "", s); if (s != "") print "test:" norm(s); next }
      /^ *● / { s = $0; sub(/^ *● /, "", s); print "test:" s; next }
      match($0, /[A-Za-z0-9_.\/-]+\.[A-Za-z0-9]+:[0-9]+(:[0-9]+)?:/) {
        loc = substr($0, RSTART, RLENGTH); msg = substr($0, RSTART + RLENGTH)
        f = loc; sub(/:[0-9]+(:[0-9]+)?:$/, "", f); sub(/^\.\//, "", f)
        if (f ~ /^\/\//) next
        print "at:" f ": " norm(msg)
      }' | sort -u > "$tmpf"
    if [ -s "$tmpf" ]; then cat "$tmpf"
    else
      # When no format matches, hash the normalized output tail to recognize repeated failures.
      t=$(strip_ansi < "$2" | sed -e 's/[0-9][0-9]*/#/g' -e 's/[[:space:]][[:space:]]*/ /g' -e 's/^ //' -e 's/ $//' | grep -v '^$' | tail -20 | cksum | cut -d' ' -f1)
      [ -z "$(strip_ansi < "$2" | tr -d '[:space:]')" ] || echo "tail:$t"
    fi ;;
  findings)
    [ -f "$2" ] || die "Verdict file $2 is missing"
    jq -r '[(.findings // [])[] | select(.block == true) | "\(.axis // "?") \((.where // "") | split(" ")[0] | sub(":[0-9].*$"; "") | sub("#.*$"; ""))"] | unique | .[]' "$2" ;;
  comment)
    [ -f "$2" ] || die "Comment file $2 is missing"
    awk -F'|' 'NF >= 6 { b = $4; gsub(/ /, "", b); if (b != "예") next
      a = $3; gsub(/ /, "", a); w = $6; sub(/^ +/, "", w); sub(/ .*$/, "", w); sub(/:[0-9].*$/, "", w); sub(/#.*$/, "", w)
      print a " " w }' "$2" | sort -u ;;
  judge)
    [ $# -eq 4 ] || die "Usage: fail-sig.sh judge <signature file> <new items file> <consecutive failures>"
    sig="$2"; new="$3"; n="$4"; cap="${ALICE_FAIL_CAP:-5}"
    case "$n" in ''|*[!0-9]*) die "Consecutive failures must be an integer" ;; esac
    [ -f "$new" ] || die "New items file $new is missing"
    verdict=new; shared=""
    if [ "$n" -ge 2 ]; then
      if [ ! -s "$sig" ] || [ ! -s "$new" ]; then shared="(No failure items extracted. Only the consecutive cap applies.)"
      else
        shared=$(grep -Fxf "$sig" "$new" | head -3 | tr '\n' ';' | sed 's/;$//')
        [ -z "$shared" ] || verdict=same
      fi
      [ "$verdict" = same ] || [ "$n" -lt "$cap" ] || verdict=cap
    fi
    mkdir -p "$(dirname "$sig")" && cp "$new" "$sig" || die "Could not write $sig"
    case "$verdict" in
      same) echo "same $shared"; exit 12 ;;
      cap) echo "cap"; exit 12 ;;
      *) echo "new"; exit 0 ;;
    esac ;;
  *) die "Unknown command $1" ;;
esac
}
main "$@"; exit
