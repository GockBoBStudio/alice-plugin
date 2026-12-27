#!/bin/bash
# changeset.sh [<row>] [--base <commit>] [--head <commit>] [--root <dir>] [--state-dir <dir>] [--t1-paths "<glob...>"] [--no-fold]
# --staged-new <row> prints new staged paths outside the area, one per line, relative to HEAD in --root. Exit 0 without folding or intent diff.
# Report a row's changeset as one JSON object on stdout for the caller to judge.
#   0   HEAD is unchanged and there are no out-of-area files, overlaps or T1 candidates.
#   10  The main agent must consider items listed in needs_judgment.
#   2   Usage or state error, such as unknown base, missing plan row or non-ancestor base.
# Use --base or the base field in the row state file (schema and access through rowstate.sh).
# With only --base and no row, report files and T1 items without area or overlap checks.
# --head <commit> checks only committed changes between base and head for review, without folding or switching to the recorded worktree.
#   It implies --no-fold and passes the supplied commit as the intent diff head, as merge-row.sh does.
#   --root can be the main worktree. Read settings and plans from the target-side --root without changing Git state or files.
# Sequence
#   1. If HEAD moved from base, report the commits and fold them into the changeset with git reset --soft <base>.
#      Append a .folded record when row state exists. With --no-fold, report only.
#      Use the worktree recorded in row state or exit 2 if it is missing.
#   2. List git diff --name-only <base> paths, including commits and working tree changes, plus untracked files.
#   3. Identify paths outside the row's area globs. Read plans and settings from the main worktree's target branch
#      so area edits made after the row branch diverged are visible.
#   4. Find paths that overlap the areas of other recorded rows whose status is not done.
#   2'. With --head and a row, compare head plan files to the base plans with the completion applied (plan-row.sh record).
#       Put exact completion changes in row_record and exempt them from the area check. Other plan edits stay subject to it.
#   5. T1 candidates come from "t1 paths" (or --t1-paths) glob hits and nonempty output from the configured "intent diff" against base.
#      An intent diff command failure also requires judgment.
# Globs support ** across directories, * within one name, ? for one character, [..] and {a,b}. A trailing / covers descendants.
# A literal path matches itself and its descendants. Split areas on commas outside braces.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "changeset: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq is required"
. "$here/jq.bash"

row=""; base=""; head_arg=""; root=""; state_dir=""; t1_override=""; t1_set=0; fold=1; staged_new=0
while [ $# -gt 0 ]; do
  case "$1" in
    --base) [ $# -ge 2 ] || die "--base requires a commit"; base="$2"; shift 2 ;;
    --head) [ $# -ge 2 ] || die "--head requires a commit"; head_arg="$2"; fold=0; shift 2 ;;
    --root) [ $# -ge 2 ] || die "--root requires a directory"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir requires a directory"; state_dir="$2"; shift 2 ;;
    --t1-paths) [ $# -ge 2 ] || die "--t1-paths requires a glob"; t1_override="$2"; t1_set=1; shift 2 ;;
    --staged-new) staged_new=1; shift ;;
    --no-fold) fold=0; shift ;;
    -*) die "Unknown option $1" ;;
    *) [ -z "$row" ] || die "Specify one row"; row="$1"; shift ;;
  esac
done
if [ -z "$root" ]; then
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "Outside a Git repository. Specify --root <dir>."
fi
cd "$root" || die "Could not enter $root"
root=$(pwd -P)
g() { git -c core.quotepath=off "$@"; }
main_wt=$(git worktree list --porcelain | awk '/^worktree /{ print substr($0, 10); exit }')
main_wt=$(cd "$main_wt" 2>/dev/null && pwd -P) || die "Could not find the main worktree"
# With --head, read plans and settings from the target-side --root supplied by the caller. GitHub review uses a temporary base worktree.
[ -z "$head_arg" ] || main_wt="$root"

rs() { "$here/rowstate.sh" --root "$root" ${state_dir:+--state-dir "$state_dir"} "$@"; }
have_state=false
if [ -n "$row" ]; then
  state_rows=$(rs rows) || exit 2
  if grep -Fxq -- "$row" <<< "$state_rows"; then have_state=true; fi
fi

jl() { printf '%s\n' "$1" | jq -Rn '[inputs | select(length > 0)]'; }

. "$here/glob-lib.bash"

# plan_area <row> [body] prints the row body after its ID plus indented "outside area:" lines, or one area glob per line if body is omitted. Missing rows exit 3.
plan_area() {
  local glob
  local -a files
  glob=$("$here/ap-config.sh" --root "$main_wt" "plan files") || return 2
  local IFS=
  shopt -s nullglob
  files=("$main_wt"/$glob)
  shopt -u nullglob
  [ "${#files[@]}" -gt 0 ] || return 3
  awk -v id="$1" -v mode="${2:-}" '
  FNR == 1 { if (inblk) exit; sect = 0; fence = 0; while ((getline l < FILENAME) > 0) if (l ~ /^## Rows( |$)/) { sect = 1; break }; close(FILENAME); insect = !sect }
  { sub(/\r$/, "") }
  inblk {
    if ($0 ~ /^[ \t]+[^ \t]/) {
      l = $0
      if (sub(/^[ \t]+outside area:[ \t]*/, "", l)) print l
      next
    }
    exit
  }
  /^```/ { fence = !fence; next }
  fence { next }
  /^## / { if (sect) insect = ($0 ~ /^## Rows( |$)/); next }
  !insect { next }
  /^- \[ \] / {
    s = substr($0, 7)
    sub(/^hold-(decision|blocked)(\([^)]*\))? /, "", s)
    split(s, w, " ")
    if (w[1] "" != id "") next
    found = 1
    if (mode == "body") {
      sub(/^[^ ]+ */, "", s)
      sub(/ — (accept|depends|area|grade|caps|verify|kind):.*/, "", s)
      print s
      inblk = 1
      next
    }
    n = split(s, parts, " — ")
    for (j = 2; j <= n; j++) if (sub(/^area: +/, "", parts[j])) break
    if (j > n) next
    rest = parts[j]
    depth = 0; cur = ""
    for (i = 1; i <= length(rest); i++) {
      c = substr(rest, i, 1)
      if (c == "{") depth++
      if (c == "}") depth--
      if (c == "," && depth == 0) { gsub(/^ +| +$/, "", cur); if (cur != "") print cur; cur = "" }
      else cur = cur c
    }
    gsub(/^ +| +$/, "", cur); if (cur != "") print cur
  }
  END { exit found ? 0 : 3 }' "${files[@]}"
}

if [ "$staged_new" -eq 1 ]; then
  [ -n "$row" ] && [ -z "$head_arg" ] || die "--staged-new requires a row and cannot be combined with --head"
  area=$(plan_area "$row") || die "Could not read the area for row $row"
  set -o pipefail
  # During a staged target merge, consider only new paths absent from both HEAD and MERGE_HEAD.
  if mh=$(g rev-parse -q --verify MERGE_HEAD); then
    g diff --cached --no-renames --diff-filter=A --name-only HEAD -- | sort > "${TMPDIR:-/tmp}/cs-new.$$" || exit 2
    g diff --cached --no-renames --diff-filter=A --name-only "$mh" -- | sort | comm -12 "${TMPDIR:-/tmp}/cs-new.$$" - | gfilter nomatch "$area"; rc=$?
    rm -f "${TMPDIR:-/tmp}/cs-new.$$"; [ "$rc" -eq 0 ] || exit 2
    exit 0
  fi
  g diff --cached --no-renames --diff-filter=A --name-only HEAD -- | gfilter nomatch "$area" || exit 2
  exit 0
fi

if [ -z "$base" ]; then
  [ -n "$row" ] || die "A base commit is required. Specify a row or --base."
  [ "$have_state" = true ] || die "No state file for row $row (see rowstate.sh dir). Specify --base."
  base=$(rs get "$row" base) || die "State file for row $row has no base"
fi
base_c=$(git rev-parse --verify -q "$base^{commit}") || die "Base $base is not a commit"
if [ "$have_state" = true ] && [ -z "$head_arg" ]; then
  rec_wt=$(rs get "$row" worktree) || rec_wt=""
  if [ -n "$rec_wt" ] && [ "$(cd "$rec_wt" 2>/dev/null && pwd -P)" != "$root" ]; then
    cd "$rec_wt" 2>/dev/null || die "Could not enter the recorded worktree $rec_wt for row $row"
    root=$(pwd -P)
    echo "changeset: Using the recorded worktree $root for row $row" >&2
  fi
fi

# Moved HEAD (--head reports committed changes without folding or treating the supplied head as executor movement).
if [ -n "$head_arg" ]; then
  head=$(git rev-parse --verify -q "$head_arg^{commit}") || die "--head $head_arg is not a commit"
  git merge-base --is-ancestor "$base_c" "$head" || die "Base $base_c is not an ancestor of --head $head"
else
  head=$(git rev-parse HEAD)
fi
head_moved=false
commits=""
folded=false
if [ -z "$head_arg" ] && [ "$head" != "$base_c" ]; then
  git merge-base --is-ancestor "$base_c" "$head" || die "Base $base_c is not an ancestor of HEAD $head. Cannot fold commits from a diverged or behind HEAD."
  head_moved=true
  commits=$(g log --format='%h %s' "$base_c..$head")
  if [ "$fold" -eq 1 ]; then
    git reset --soft "$base_c" || die "git reset --soft $base_c failed"
    folded=true
    if [ "$have_state" = true ]; then
      printf '%s\n' "$commits" | rs fold "$row" "$head" "$base_c" || die "Could not record folded commits in the row state file"
    fi
  fi
fi

if [ -n "$head_arg" ]; then
  files=$(g diff --no-renames --name-only "$base_c" "$head" | sort -u)
else
  files=$({ g diff --no-renames --name-only "$base_c"; g ls-files --others --exclude-standard; } | sort -u)
fi

record=""
if [ -n "$head_arg" ] && [ -n "$row" ] && [ -n "$files" ]; then
  pglob=$("$here/ap-config.sh" --root "$main_wt" "plan files") || exit 2
  finished=""
  pfiles=$(printf '%s\n' "$files" | gfilter match "$pglob")
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    old_text=$(g show "$base_c:$f" 2>/dev/null && printf x) || continue
    want=$(printf '%s' "${old_text%x}" | "$here/plan-row.sh" record "$row" 2>/dev/null && printf x)
    case $? in
      4)
        if ! g cat-file -e "$head:$f" 2>/dev/null; then
          finished=$f
          record="$record$f"$'\n'
        fi
        continue ;;
      0) ;;
      *) continue ;;
    esac
    got=$(g show "$head:$f" 2>/dev/null && printf x) || continue
    [ "$want" != "$old_text" ] || continue
    [ "$want" != "$got" ] || record="$record$f"$'\n'
  done <<EOF2
$pfiles
EOF2
  f=docs/autopilot/roadmap.md
  if [ -n "$finished" ] && old_text=$(g show "$base_c:$f" 2>/dev/null && printf x) &&
     want=$(printf '%s' "${old_text%x}" | "$here/plan-row.sh" roadmap "$finished" && printf x) &&
     got=$(g show "$head:$f" 2>/dev/null && printf x) && [ "$want" != "$old_text" ] && [ "$want" = "$got" ]; then
    record="$record$f"$'\n'
  fi
  record=$(printf '%s' "$record" | sed '/^$/d')
  [ -z "$record" ] || files=$(printf '%s\n' "$files" | grep -vxF -- "$record" || true)
fi

area=""; outside=""; listed=""; overlap='{}'
if [ -n "$row" ]; then
  area=$(plan_area "$row"); rc=$?
  [ "$rc" -eq 0 ] || die "Could not find row $row in the plan files. Check the row and plan file settings (exit $rc)."
  if [ -n "$area" ]; then
    outside=$(printf '%s\n' "$files" | gfilter nomatch "$area")
  else
    outside="$files"
  fi
  if [ -n "$outside" ]; then
    body=$(plan_area "$row" body) || die "Could not read the plan body for row $row"
    # Require each complete path as a separate entry. Partial filenames or parent directories do not count.
    listed=$(BODY="$body" awk '
      BEGIN {
        nl = split(ENVIRON["BODY"], lines, /\n/)
        for (ln = 1; ln <= nl; ln++) {
          n = split(lines[ln], spans, /`/)
          sep = (ln == 1) ? "[[:space:],()]+" : "[[:space:],]+"
          for (i = 1; i <= n; i++) {
            if (i % 2 == 0) { if (spans[i] != "") names[spans[i]] = 1 }
            else {
              m = split(spans[i], words, sep)
              for (j = 1; j <= m; j++) if (words[j] != "") names[words[j]] = 1
            }
          }
        }
      }
      $0 in names { print }' <<< "$outside") || exit 2
  fi
  for oid in $state_rows; do
    [ "$oid" != "$row" ] || continue
    [ "$(rs get "$oid" status)" != "done" ] || continue
    oarea=$(plan_area "$oid") || continue
    [ -n "$oarea" ] || continue
    hit=$(printf '%s\n' "$files" | gfilter match "$oarea")
    [ -z "$hit" ] || overlap=$(printf '%s' "$overlap" | jq -c --arg r "$oid" --argjson f "$(jl "$hit")" '.[$r] = $f')
  done
fi

if [ "$t1_set" -eq 1 ]; then t1_globs="$t1_override"; else t1_globs=$("$here/ap-config.sh" --root "$main_wt" "t1 paths" 2>/dev/null) || t1_globs=""; fi
t1=""
if [ -n "$t1_globs" ]; then
  t1=$(printf '%s\n' "$files" | gfilter match "$(printf '%s\n' "$t1_globs" | tr -s ' ' '\n')")
fi
intent_cmd=$("$here/ap-config.sh" --root "$main_wt" "intent diff" 2>/dev/null) || intent_cmd=""
intent_out=""; intent_rc=0
if [ -n "$intent_cmd" ]; then
  if [ -n "$head_arg" ]; then
    intent_out=$(cd "$main_wt" && bash -c "${intent_cmd//<base>/$base_c} \"\$1\"" changeset "$head" 2>&1); intent_rc=$?
  else
    intent_out=$(cd "$root" && bash -c "${intent_cmd//<base>/$base_c}" 2>&1); intent_rc=$?
  fi
fi

needs='[]'
add_need() { needs=$(printf '%s' "$needs" | jq -c --arg n "$1" '. + [$n]'); }
[ "$head_moved" = false ] || add_need "head_moved: executor created commits that belong in the changeset"
[ -z "$outside" ] || add_need "outside_area: files outside the row area: $(printf '%s\n' "$outside" | wc -l | tr -d ' ')"
[ "$overlap" = '{}' ] || add_need "overlap: overlap with another active row. Update from the target branch and recheck."
[ -z "$t1" ] || add_need "t1: files matching T1 paths: $(printf '%s\n' "$t1" | wc -l | tr -d ' ')"
[ "$intent_rc" -eq 0 ] || add_need "intent_diff_failed: intent diff command exited $intent_rc"
{ [ -z "$intent_out" ] || [ "$intent_rc" -ne 0 ]; } || add_need "intent_diff: intent checks changed"

jq -n \
  --arg row "$row" --arg base "$base_c" --arg head "$head" \
  --argjson head_moved "$head_moved" --argjson folded "$folded" \
  --argjson commits "$(jl "$commits")" --argjson files "$(jl "$files")" \
  --argjson area "$(jl "$area")" --argjson outside "$(jl "$outside")" --argjson listed "$(jl "$listed")" \
  --argjson overlap "$overlap" --argjson t1 "$(jl "$t1")" --argjson record "$(jl "$record")" \
  --arg intent_cmd "$intent_cmd" --arg intent_out "$intent_out" --argjson intent_rc "$intent_rc" \
  --argjson needs "$needs" '
  {row: (if $row == "" then null else $row end), base: $base, head: $head,
   head_moved: $head_moved, folded: $folded, folded_commits: $commits,
   file_count: ($files | length), files: $files, row_record: $record,
   area: (if $row == "" then null else $area end),
   outside_area: $outside, listed_outside: $listed, overlap: $overlap,
   t1_candidates: $t1, t1_count: ($t1 | length),
   intent_diff: (if $intent_cmd == "" then null else {exit: $intent_rc, output: $intent_out} end),
   needs_judgment: $needs}'
[ "$(printf '%s' "$needs" | jq length)" -eq 0 ] && exit 0
exit 10
}

main "$@"; exit
