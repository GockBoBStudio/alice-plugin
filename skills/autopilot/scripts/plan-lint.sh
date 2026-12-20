#!/bin/bash
# plan-lint.sh [--root <config root>] [--dir <plan tree>] validates the plugin's plan row format.
# The docs-only gate calls it when plans change. It runs independently of the project's check command.
# Read the plan files glob from --root and the plans from --dir (default --root).
# Like ap-status.sh, read unchecked checklist rows outside fenced code and inside ## Rows when present.
# Require area paths. Reject trivial acceptance on code or tests and warn when acceptance duplicates the project check.
# Validate hold prefixes and row IDs using the same requirements as init.sh.
# Detect duplicate IDs across plan files and missing accept or depends fields.
# Check dependency IDs, caps vocabulary and optional grade (high, mid or low). dispatch.sh can supply an omitted grade.
# Print file:line: reason per invalid row. Missing plan matches are allowed without --dir, or when --dir is a Git top level, for projects that keep plans outside the repository.
# An explicit --dir falls back to plan_*.md files directly in that directory when the glob matches nothing. A non-top-level --dir with no plan file fails.
# Exit 0 on success, 1 for format errors or 2 for configuration errors.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "plan-lint: $*" >&2; exit 2; }
root=""; dir=""; dir_set=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root requires a directory"; root="$2"; shift 2 ;;
    --dir) [ $# -ge 2 ] || die "--dir requires a directory"; dir="$2"; dir_set=1; shift 2 ;;
    *) die "Unknown argument $1" ;;
  esac
done
[ -n "$root" ] || root=$(git rev-parse --show-toplevel 2>/dev/null) || die "Outside a Git repository. Specify --root <dir>."
[ -n "$dir" ] || dir="$root"
cd "$dir" 2>/dev/null || die "Could not enter $dir"
glob=$("$here/ap-config.sh" --root "$root" "plan files") || exit 2
local_files=()
local IFS=
shopt -s nullglob
for f in $glob; do [ -f "$f" ] && local_files+=("$f"); done
if [ "${#local_files[@]}" -eq 0 ] && [ -n "$dir_set" ]; then
  for f in plan_*.md; do [ -f "$f" ] && local_files+=("$f"); done
fi
shopt -u nullglob
roadmap=docs/autopilot/roadmap.md
if [ -f "$roadmap" ]; then
  links=$("$here/plan-row.sh" roadmap - < "$roadmap") || exit 2
  while IFS= read -r path; do
    [ -z "$path" ] || printf '%s\n' "${local_files[@]}" | grep -Fxq -- "$path" || { echo "$roadmap: Missing plan file $path" >&2; exit 1; }
  done <<< "$links"
fi
if [ "${#local_files[@]}" -eq 0 ]; then
  if [ -n "$dir_set" ]; then
    top=$(git rev-parse --show-toplevel 2>/dev/null) || top=""
    if [ -z "$top" ] || [ "$(pwd -P)" != "$(cd "$top" && pwd -P)" ]; then
      echo "plan-lint: No plan files in $dir" >&2
      exit 1
    fi
  fi
  echo "plan-lint: No plan files match $glob in $dir. Nothing to check." >&2
  exit 0
fi
check=$("$here/ap-config.sh" --root "$root" --optional check) || exit 2
prmode=$("$here/ap-config.sh" --root "$root" --optional "review env") || exit 2
suspects=$(CHECK="$check" PRMODE="$prmode" awk -v vocab="$("$here/caps.sh" vocab)" '
  function bad(msg) { printf "%s:%d: %s\n", FILENAME, FNR, msg > "/dev/stderr"; errs++ }
  function noop(cmd,   count, commands, j, part) {
    sub(/[[:space:]]+#.*/, "", cmd)
    count = split(cmd, commands, /;|&&|\|\|/)
    for (j = 1; j <= count; j++) {
      part = commands[j]
      sub(/[[:space:]]*>[[:space:]]*\/dev\/null[[:space:]]*$/, "", part)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", part)
      if (part ~ /^#/) break
      if (part != "" && part !~ /^(((\/usr)?\/bin\/)?(true|:|echo|printf)([[:space:]][^|<>]*)?|exit([[:space:]]+0+)?)$/) return 0
    }
    return 1
  }
  function idok(x) { return x != "" && x != "none" && x !~ /^[.\/-]/ && x !~ /[ \/*]/ && x !~ /[:.]$/ }
  FNR == 1 { sect = 0; fence = 0; while ((getline l < FILENAME) > 0) if (l ~ /^## Rows( |$)/) { sect = 1; break }; close(FILENAME); insect = !sect }
  /^```/ { fence = !fence; next }
  fence { next }
  /^## 행( |$)/ { bad("## Rows"); next }
  /^## / { if (sect) insect = ($0 ~ /^## Rows( |$)/); next }
  !insect { next }
  /^- \[ \] / {
    s = substr($0, 7)
    if (s ~ /^보류-/) { bad("hold-decision / hold-blocked"); next }
    if (s ~ /^hold-($| |decision|blocked)/) {
      if (match(s, /^hold-(decision|blocked)(\([^)]*\))? /)) s = substr(s, RLENGTH + 1)
      else { bad("Expected hold prefix \"hold-<kind>(<reason>) <ID> …\""); next }
    }
    split(s, w, " "); raw = w[1]
    if (!idok(raw)) { bad("Could not read the row ID: \"" raw "\""); next }
    if (raw in seen) bad("Duplicate row ID " raw " (" seen[raw] ")")
    else seen[raw] = FILENAME ":" FNR
    n = split($0, parts, " — "); has_dep = has_acc = 0; acc = area = ""
    for (i = 2; i <= n; i++) {
      p = parts[i]
      if (p ~ /^(인수|의존|영역|등급|능력|확인|종류):/ || p ~ /^accept: *(사람|비용):/ || p ~ /^depends: *없음 *$/) bad("migrate-en.sh")
      if (sub(/^depends: */, "", p)) {
        has_dep = 1
        gsub(/ +$/, "", p)
        if (p != "none") {
          m = split(p, d, ",")
          for (k = 1; k <= m; k++) { gsub(/^ +| +$/, "", d[k]); if (!idok(d[k])) bad("Invalid dependency ID: \"" d[k] "\" (list IDs separated by commas or use none)") }
        }
      } else if (sub(/^accept:[[:space:]]*/, "", p)) {
        sub(/[[:space:]]+$/, "", p)
        if (has_acc) bad("Duplicate accept field")
        has_acc = 1
        if (p == "") bad("Row " raw " has an empty accept field")
        acc = p
      } else if (sub(/^area: +/, "", p)) {
        if (area != "") bad("Duplicate area field")
        area = p
      }
      else if (sub(/^caps: */, "", p)) { gsub(/ +$/, "", p); m = split(p, c, /[, ]+/); for (k = 1; k <= m; k++) if (c[k] != "" && index(" " vocab " ", " " c[k] " ") == 0) bad("Unknown capability \"" c[k] "\" (supported: " vocab ")") }
      else if (sub(/^verify: */, "", p)) { gsub(/ +$/, "", p); if (p == "") bad("Row " raw " has an empty verify field. Describe what to observe during hands-on QA.") }
      else if (sub(/^grade: */, "", p)) { gsub(/ +$/, "", p); if (p != "high" && p != "mid" && p != "low") bad("Grade must be high, mid or low: \"" p "\" (required by dispatch.sh)") }
    }
    if (area !~ /[^,[:space:]]/) bad("Row " raw " has no area paths")
    if (acc != "" && acc == ENVIRON["CHECK"]) printf "%s:%d: Warning: acceptance for row %s duplicates the configured check%s\n", FILENAME, FNR, raw, (ENVIRON["PRMODE"] == "github-pr" ? " (the PR runs it)" : "") > "/dev/stderr"
    if (acc != "" && noop(acc)) {
      # Commas inside braces are part of the path glob.
      depth = 0; path = ""
      for (i = 1; i <= length(area)+1; i++) {
        ch = substr(area, i, 1)
        if (ch == "{") depth++
        if (ch == "}") depth--
        if (ch == "" || (ch == "," && !depth)) {
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", path)
          if (path != "") print FILENAME ":" FNR ": row " raw "\t" path
          path = ""
        } else path = path ch
      }
    }
    if (!has_acc) bad("Row " raw " lacks \"— accept: <command|human: …|cost: …>\"")
    if (!has_dep) bad("Row " raw " lacks \"— depends: <ID, …|none>\"")
  }
  END { exit errs ? 1 : 0 }' "${local_files[@]}") || { echo "plan-lint: Invalid plan row format" >&2; exit 1; }
if [ -n "$suspects" ]; then
  . "$here/glob-lib.bash"
  tracked=$(git -c core.quotepath=off ls-files 2>/dev/null || git -C "$root" -c core.quotepath=off ls-files 2>/dev/null) || tracked=""
  while IFS=$'\t' read -r label path; do
    paths="$path"
    case "$path" in
      *[\*\?\[\{]*) paths="$path"$'\n'"$(gfilter match "$path" <<< "$tracked")" || exit 2 ;;
    esac
    kinds=$("$here/change-kind.sh" --root "$root" <<< "$paths") || exit 2
    if grep -qE '^(code|test)' <<< "$kinds"; then
      echo "$label acceptance does not verify behavior ($path)" >&2
      exit 1
    fi
  done <<< "$suspects"
fi
echo "plan-lint: Plan files passed: ${#local_files[@]}"
}
main "$@"; exit
