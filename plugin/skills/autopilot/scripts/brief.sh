#!/bin/bash
# Assemble an executor brief from source files or check an existing brief for completeness.
#   brief.sh [--root <dir>] <row>            Print the brief. Exit 2 for missing or empty sources and identify them.
#   brief.sh [--root <dir>] --check <file>   Check that guardrail items, active cautions and working rules are present.
#                                            Exit 2 with a list of omissions when incomplete.
# Sources include the section named by "guardrails" in the project's CLAUDE.md and all active entries from "cautions",
# grouped under ### headings. Include the plan row, its indented metadata and section, paths cited there,
# and "executor tests" and "baseline tests". The main agent runs "check" and "full check".
# work_rules defines the shared Working rules section covering design, intent checks, scope, comments, reporting
# and the lines dispatch.sh looks for: commands the executor could not run and the completion marker.
# Read Work procedure from plugin/skills/work/executor.md and Principles from the selected kind and the shared TSV group.
# Include the principle bodies without front matter and record all their sources.
# Keep the existing row/plan header and per-source SHA-256 metadata. Paths are relative to the root unless outside it.
# Include brief.sh itself in the source hashes.
# Make targets in the guardrails table must exist in the root Makefile.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)

root=""; mode="build"; arg=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || { echo "--root requires a directory" >&2; exit 2; }; root="$2"; shift 2 ;;
    --check) [ $# -ge 2 ] || { echo "--check requires a brief file" >&2; exit 2; }; mode="check"; arg="$2"; shift 2 ;;
    -*) echo "Unknown option $1" >&2; exit 2 ;;
    *) [ -z "$arg" ] || { echo "Specify one row" >&2; exit 2; }; arg="$1"; shift ;;
  esac
done
[ -n "$arg" ] || { echo "Usage: brief.sh [--root <dir>] <row> | --check <brief file>" >&2; exit 2; }
if [ -z "$root" ]; then
  root=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "Outside a Git repository. Specify the project root with --root <dir>." >&2; exit 2; }
fi
root=$(cd "$root" && pwd -P) || exit 2
md="$root/CLAUDE.md"
TAB=$(printf '\t')

errs=""
err() { errs="$errs$1
"; }
die_if_errs() { [ -z "$errs" ] && return 0; printf '%s' "$errs" >&2; exit 2; }
cfg() { "$here/ap-config.sh" --root "$root" "$@"; }
work_dir=$(cd "$here/../../work" 2>/dev/null && pwd -P) || work_dir="$here/../../work"
executor_md="$work_dir/executor.md"; principles_tsv="$work_dir/principles.tsv"
[ -f "$executor_md" ] || err "Work procedure file $executor_md is missing. Check the plugin installation."
[ -f "$principles_tsv" ] || err "Principles table $principles_tsv is missing. Check the plugin installation."
# has_kind <key> succeeds when principles.tsv defines that row kind.
has_kind() { [ "$1" != common ] && awk -F '\t' -v k="$1" '!/^#/ && NF >= 2 && $1 == k { f = 1 } END { exit !f }' "$principles_tsv"; }
# bundle <key> prints unique principle names, shared entries first.
bundle() {
  awk -F '\t' -v k="$1" '
    /^#/ || NF < 2 { next }
    { m[$1] = $2 }
    END {
      n = split(m["common"] "," m[k], a, ",")
      for (i = 1; i <= n; i++) if (a[i] != "" && !seen[a[i]]++) print a[i]
    }' "$principles_tsv"
}

section() {
  awk -v t="$2" -v pre="${3:-}" '
    { sub(/\r$/, "") }
    /^# / || /^## / {
      if (insec) exit
      if (substr($0, 1, 3) == "## ") {
        h = substr($0, 4)
        if (h == t || (pre != "" && index(h, t " ") == 1)) { insec = 1; found = 1; next }
      }
    }
    insec { buf[++n] = $0 }
    END {
      if (!found) exit 1
      s = 1; while (s <= n && buf[s] ~ /^[ \t]*$/) s++
      e = n; while (e >= s && buf[e] ~ /^[ \t]*$/) e--
      for (i = s; i <= e; i++) print buf[i]
    }' "$1"
}

sha() { "$here/sha256.sh" "$1"; }
rel() { case "$1" in "$root"/*) printf '%s\n' "${1#"$root"/}" ;; *) printf '%s\n' "$1" ;; esac; }

guard_title=$(cfg "guardrails") || err "Missing guardrails key in the CLAUDE.md autopilot section"
guard=""
if [ ! -f "$md" ]; then
  err "$md is missing"
elif [ -n "$guard_title" ]; then
  if ! guard=$(section "$md" "$guard_title"); then
    err "Guardrails section '## $guard_title' is missing from CLAUDE.md"
  elif [ -z "$guard" ]; then
    err "Guardrails section '## $guard_title' is empty"
  fi
fi

cautions_file=""
if cpath=$(cfg "cautions" 2>/dev/null); then
  cautions_file="$root/$cpath"
  [ -f "$cautions_file" ] || err "Cautions file $cpath is missing"
fi
# cautions emits line number, section and active entry as TSV, or BAD<TAB>line number for an invalid marker.
cautions() {
  awk '
    /^# / { inany = 0; next }
    /^## / { s = substr($0, 4); inany = 1; next }
    !inany || $0 ~ /^[ \t]*$/ { next }
    {
      i = index($0, "] ")
      if (substr($0, 1, 3) != "- [" || i == 0) { print "BAD\t" NR; next }
      m = substr($0, 4, i - 4); text = substr($0, i + 2)
      if (m != "active" && m != "main-only" && m !~ /^expired\(.+\)$/) { print "BAD\t" NR; next }
      if (m == "active") print NR "\t" s "\t" text
    }' "$cautions_file"
}
load_cautions() {
  cautions_ok=""
  [ -n "$cautions_file" ] && [ -f "$cautions_file" ] || return 0
  local out n rest
  out=$(cautions)
  while IFS="$TAB" read -r n rest; do
    case "$n" in
      "") ;;
      BAD) err "Cautions $(rel "$cautions_file"):$rest: missing or invalid marker(- [active] / - [main-only] / - [expired(<date>, <replacement line>)])" ;;
      *) cautions_ok="$cautions_ok$n$TAB$rest
" ;;
    esac
  done <<EOF
$out
EOF
  [ -n "$cautions_ok" ] || err "Cautions file $(rel "$cautions_file") has no active entries"
}

work_rules() {
  cat <<'EOF'
- Design: Start with the row goal and acceptance criteria. Find equivalent mechanisms (schema languages, renderers, checkers and execution paths) across the codebase. Design the simplest unified end state before implementing.
- Intent checks: Interfaces may change while intent checks pass. On failure fix the code. Never change checks or exception markers. If a check blocks a correct change, stop before implementing that part. Report a proposed check diff, revised intent statement, rationale and recommendation.
- Scope: Report out-of-row work for handoff. For ambiguous choices proceed with the default and flag it in the report.
- Area: Never edit outside the row "area:". Report any necessary exceptions without making them.
- Never commit, push or merge. Leave changes in the working tree.
- Keep limitations and follow-ups in the report and out of comments.
- Report: changed files, decisions with proposed tiers (T1, T2 or T3 each), remaining work and reasons, tests and results, pending decisions and options.
- Commands not run: For each test or acceptance command you could not run, put `ALICE_NOT_RUN: <exact command>` on its own line in the final report, before the completion line. dispatch.sh lists them for the main agent.
- Completion: End the final report with `ALICE_DONE` alone on the last line. dispatch.sh counts a run without it as unfinished.
EOF
}

guard_items() {
  printf '%s\n' "$guard" | awk '
    /^- / { t = substr($0, 3); n = index(t, ":"); print "Guardrail: " (n ? substr(t, 1, n - 1) : t) "\t" t; next }
    /^\|/ {
      rows++
      if (rows <= 2) next
      c = $0; sub(/^\| */, "", c); n = index(c, "|"); c = substr(c, 1, n - 1); sub(/ +$/, "", c)
      k = index(c, ":"); print "Guardrail table: " (k ? substr(c, 1, k - 1) : c) "\t" $0
    }'
}

if [ "$mode" = "check" ]; then
  [ -f "$arg" ] || { echo "Brief file $arg is missing" >&2; exit 2; }
  load_cautions
  die_if_errs
  miss=""
  while IFS="$TAB" read -r label text; do
    [ -n "$text" ] || continue
    grep -qF -e "$text" "$arg" || miss="$miss$label
"
  done <<EOF
$(guard_items)
EOF
  while IFS="$TAB" read -r n sec text; do
    [ -n "$text" ] || continue
    grep -qF -e "$text" "$arg" || miss="${miss}Caution $(rel "$cautions_file"):$n
"
  done <<EOF
$cautions_ok
EOF
  while IFS= read -r line; do
    l="${line#- }"; grep -qF -e "$line" "$arg" || miss="${miss}Working rule: ${l%%:*}
"
  done <<EOF
$(work_rules)
EOF
  grep -qxF "## Work procedure" "$arg" || miss="${miss}Work procedure section
"
  grep -qE "^## Principles" "$arg" || miss="${miss}Principles section
"
  [ -z "$miss" ] && exit 0
  echo "Missing from brief $arg:" >&2
  printf '%s' "$miss" | sed 's/^/- /' >&2
  exit 2
fi

# Match a row ID on checklist or table rows, allowing bold IDs and a hold prefix on checklist rows.
# Prefer checklist rows across all plan files so a coincidental ID in an explanatory table is ignored.
# Use a table row only in the absence of a checklist row. Search ## Rows if present, otherwise the whole file,
# always excluding fenced code blocks such as examples.
row="$arg"
glob=$(cfg "plan files") || err "Missing plan files key in the CLAUDE.md autopilot section"
plan_files=""
if [ -n "$glob" ]; then
  plan_files=$(cd "$root" && for f in $glob; do [ -f "$f" ] && printf '%s\n' "$f"; done)
  [ -n "$plan_files" ] || err "No plan files match $glob"
fi
hits=""
if [ -n "$plan_files" ]; then
  hits=$(cd "$root" && printf '%s\n' "$plan_files" | while IFS= read -r f; do
    awk -v id="$row" '
      function rowmatch(s,   c) {
        if (s ~ /^- \[[ x]\] /) {
          kind = substr(s, 4, 1) == "x" ? "done" : "c"; s = substr(s, 7)
          if (match(s, /^hold-(decision|blocked)(\([^)]*\))? /)) s = substr(s, RLENGTH + 1)
        }
        else if (substr(s, 1, 2) == "| ") { kind = "t"; s = substr(s, 3) }
        else return 0
        if (substr(s, 1, 2) == "**") s = substr(s, 3)
        if (index(s, id) != 1) return 0
        c = substr(s, length(id) + 1, 1)
        return c == "" || c == " " || c == "." || c == ":" || c == "|" || c == "*"
      }
      NR == FNR { if ($0 ~ /^## Rows( |$)/) sect = 1; next }
      FNR == 1 { insect = !sect; fence = 0 }
      /^```/ { fence = !fence; next }
      !fence && /^## / { if (sect) insect = ($0 ~ /^## Rows( |$)/); next }
      !fence && insect && rowmatch($0) { print FILENAME "\t" FNR "\t" kind }' "$f" "$f"
  done)
  if printf '%s\n' "$hits" | awk -F'\t' '$3 != "t" && NF { f = 1 } END { exit !f }'; then
    hits=$(printf '%s\n' "$hits" | awk -F'\t' -v OFS='\t' '$3 == "c" { print $1, $2 }')
  else
    hits=$(printf '%s\n' "$hits" | awk -F'\t' -v OFS='\t' 'NF { print $1, $2 }')
  fi
fi
nhits=$(printf '%s' "$hits" | grep -c .)
plan_file=""; row_line=""
if [ -n "$plan_files" ]; then
  if [ "$nhits" -eq 0 ]; then
    err "Could not find row $row in plan files ($glob)"
  elif [ "$nhits" -gt 1 ]; then
    err "Row $row appears in multiple places: $(printf '%s' "$hits" | tr '\t\n' ': ')"
  else
    plan_file=$(printf '%s' "$hits" | cut -f1); row_line=$(printf '%s' "$hits" | cut -f2)
  fi
fi
load_cautions

# The root Makefile must contain every target cited in the guardrails table.
targets=$(printf '%s\n' "$guard" | grep '^|' | grep -o '`make [A-Za-z0-9_.-]*' | sed 's/^`make //' | sort -u)
for t in $targets; do
  if [ ! -f "$root/Makefile" ] || ! grep -q "^$t:" "$root/Makefile"; then
    err "Guardrails table cites \`make $t\`, but the root Makefile has no such target"
  fi
done
kind=$(awk -v n="$row_line" 'NR == n' "$root/$plan_file" 2>/dev/null | awk -F ' — ' '{ for (i = 2; i <= NF; i++) if (sub(/^kind: */, "", $i)) { split($i, w, /[ ,|*]/); print w[1]; exit } }')
[ -n "$kind" ] || kind=default
if ! has_kind "$kind"; then
  echo "brief: unknown row kind '$kind'. Using the default principles. Known kinds: feature, bug, refactor, ops, default." >&2
  kind=default
fi
principle_files=""
if [ -f "$principles_tsv" ]; then
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ -f "$work_dir/principles/$p.md" ]; then principle_files="$principle_files$work_dir/principles/$p.md
"
    else err "Principle $p has no file at $work_dir/principles/$p.md"; fi
  done <<EOF
$(bundle "$kind")
EOF
fi
die_if_errs

row_text=$(awk -v n="$row_line" 'NR == n { print; on = 1; next } on && /^[ \t]+[^ \t]/ { print; next } on { exit }' "$root/$plan_file")
detail=$(awk -v id="$row" '
  /^#+ / {
    lv = index($0, " ") - 1
    if (cur && lv <= cur) cur = 0
    if (!cur && lv >= 3) {
      h = substr($0, lv + 2); c = substr(h, length(id) + 1, 1)
      if (index(h, id) == 1 && (c == "" || c == " " || c == "." || c == ":")) cur = lv
    }
  }
  cur { print }' "$root/$plan_file")
plan_dir=$(dirname "$root/$plan_file")
docs=$(printf '%s\n%s\n' "$row_text" "$detail" | grep -o '[A-Za-z0-9_./-]*\.md' | sort -u | while IFS= read -r p; do
  if [ -f "$root/$p" ]; then printf '%s\n' "$p"
  elif [ -f "$plan_dir/$p" ]; then rel "$(cd "$(dirname "$plan_dir/$p")" && pwd -P)/$(basename "$p")"
  fi
done | sort -u)
exec_tests=$(cfg --optional "executor tests") || exit 2
base_tests=$(cfg --optional "baseline tests") || exit 2
prmode=$(cfg --optional "review env") || exit 2
cmd_list() { printf '%s' "$1" | tr ';' '\n' | sed -e 's/^ *//' -e 's/ *$//' -e '/^$/d' -e 's/.*/`&`/' | paste -sd ',' - | sed 's/,/, /g'; }

printf '<!-- brief.sh row=%s plan=%s -->\n' "$row" "$plan_file"
printf '<!-- source: %s sha256:%s -->\n' "$(rel "$here/brief.sh")" "$(sha "$here/brief.sh")"
for f in "$md" ${cautions_file:+"$cautions_file"} "$root/$plan_file" "$executor_md" "$principles_tsv"; do
  printf '<!-- source: %s sha256:%s -->\n' "$(rel "$f")" "$(sha "$f")"
done
while IFS= read -r f; do
  [ -n "$f" ] && printf '<!-- source: %s sha256:%s -->\n' "$(rel "$f")" "$(sha "$f")"
done <<EOF
$principle_files
EOF
printf '# Work brief for %s\n\n' "$row"
printf 'Complete the task in `%s`, row %s. Never commit, push or merge. Report when finished.\n\n' "$plan_file" "$row"
printf '## Rows (%s:%s)\n%s\n' "$plan_file" "$row_line" "$row_text"
[ -z "$detail" ] || printf '\n%s\n' "$detail"
printf '\n## Read first\n'
if [ -n "$docs" ]; then printf '%s\n' "$docs" | sed 's/^/- /'; else echo "(none)"; fi
printf '\n## Guardrails (CLAUDE.md `## %s`)\n%s\n' "$guard_title" "$guard"
printf '\n## Tests\n'
if [ "$prmode" = github-pr ]; then
  scope=""; [ -z "$exec_tests" ] || scope=$(printf ' (`executor tests`: %s)' "$(cmd_list "$exec_tests")")
  printf -- '- PR mode: the PR runs `check` and the full tests. Locally run only the tests that exercise your diff: test files in the diff and tests the test tool selects from the diff'\''s paths%s. Never search for other tests. Skip row acceptance identical to `check`; run other acceptance and report results.\n' "$scope"
elif [ -n "$exec_tests" ]; then
  printf -- '- Allowed test commands (`executor tests`): %s. Point them only at the diff'\''s paths. Run row acceptance and report results.\n' "$(cmd_list "$exec_tests")"
else
  printf -- '- Run only the tests that exercise your diff and the row acceptance command.\n'
fi
[ -z "$base_tests" ] || printf -- '- Always run before finishing regardless of the diff (`baseline tests`): %s.\n' "$(cmd_list "$base_tests")"
[ -z "$exec_tests$base_tests" ] || printf -- '- Run the listed tests exactly as written, without leading `cd` or `&&`, pipes or redirections. Some executors allow only these forms.\n'
printf -- '- Do not run full checks. The main agent runs them one at a time.\n'
printf '\n## Working rules\n'
work_rules
printf '\n## Work procedure\n'
cat "$executor_md"
printf '\n## Principles (kind: %s)\n' "$kind"
printf 'Earlier sections take precedence in case of conflict.\n'
while IFS= read -r f; do
  [ -n "$f" ] || continue
  printf '\n'
  awk 'NR == 1 && /^---$/ { fm = 1; next } fm && /^---$/ { fm = 0; next } fm { next } { sub(/^# /, "### ") } { print }' "$f" | sed '/./,$!d'
done <<EOF
$principle_files
EOF
if [ -n "$cautions_file" ]; then
  printf '\n## Cautions (%s, active entries only)\n' "$(rel "$cautions_file")"
  printf '%s' "$cautions_ok" | awk -F '\t' '$2 != last { printf "\n### %s\n", $2; last = $2 } { print "- " substr($0, length($1) + length($2) + 3) }'
fi
}

main "$@"; exit
