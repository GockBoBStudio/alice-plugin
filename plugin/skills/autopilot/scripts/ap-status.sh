#!/bin/bash
# ap-status.sh [--root <dir>] [--state-dir <dir>] [--target <branch>] [--json | --next | --can-start <row> | --accept-kind <row> | --accept-cmd <row> | --caps <row> | --qa <row>]
# Compare rowstate records with plan rows and Git branches, merge state, heads, worktrees and recorded PIDs.
#   Exit 0 when consistent.
#   Exit 10 with an explanation per issue when inconsistent.
#   Exit 2 for usage or configuration errors.
# --json prints roadmap items and unlinked plans from the root worktree. Counts come from
#        plan checkboxes. An item with no plan has plan: null and zero counts.
#        Row state is open or done. Status uses the row record when present, otherwise the plan.
# --next lists runnable row IDs in plan order. If none, exit 1 and explain what blocks each open row.
#        Runnable rows pass --can-start and have no active execution or pending merge or PR.
# --can-start <row> requires an open row without a hold, with a depends field and no open or unknown dependency.
#        A dependency counts as closed when no plan has its open row and there is a checked row, a done or cancelled record or a Row: trailer on target.
#        The row itself must not already be recorded as done or cancelled.
#        Exit 0 if runnable or 1 with a reason for dispatch.sh.
# --accept-kind <row> prints command, human, cost or none for the open row's accept field.
#        Exit 1 if the row is not open.
# --accept-cmd <row> prints command acceptance or exits 1. claude-hook.sh uses it for executor permissions.
# --caps <row> prints the caps field (empty if absent), or exits 1 if the row is not open.
# --qa <row> prints the verify field for hands-on QA (empty if absent), or exits 1 if the row is not open.
# Read checklist rows outside code fences and within ## Rows if that section exists.
# A plan row may have a hold prefix and a depends field such as "— depends: <ID, …|none>".
# Match in-progress and merge-pending records to unheld rows, done and cancelled records to checked or absent rows,
# and hold records to the same plan hold prefix.
# In GitHub PR mode, hold records can have unheld plan rows. pr-pending requires an unheld row.
# Omit held and pr-pending records from --next in PR mode.
# An in-progress row is interrupted if dispatch recorded a signal or the recorded PID is no longer a live dispatch.sh or ap-run.sh.
# Report interruption and recovery via dispatch.sh <row> --fix <instructions> as an inconsistency (exit 10). It does not occupy an executor.
# Show only recorded rows and row branches. A branch without a record is informational.
# The target defaults to the branch checked out in the main worktree.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "ap-status: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq is required"
. "$here/jq.bash"

root=""; state_dir=""; target=""; mode=table; ask=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root requires a directory"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir requires a directory"; state_dir="$2"; shift 2 ;;
    --target) [ $# -ge 2 ] || die "--target requires a branch"; target="$2"; shift 2 ;;
    --json) mode=json; shift ;;
    --next) mode=next; shift ;;
    --can-start) [ $# -ge 2 ] || die "--can-start requires a row"; mode=can; ask="$2"; shift 2 ;;
    --accept-kind) [ $# -ge 2 ] || die "--accept-kind requires a row"; mode=accept; ask="$2"; shift 2 ;;
    --accept-cmd) [ $# -ge 2 ] || die "--accept-cmd requires a row"; mode=acceptcmd; ask="$2"; shift 2 ;;
    --caps) [ $# -ge 2 ] || die "--caps requires a row"; mode=caps; ask="$2"; shift 2 ;;
    --qa) [ $# -ge 2 ] || die "--qa requires a row"; mode=qa; ask="$2"; shift 2 ;;
    *) die "Unknown argument $1" ;;
  esac
done
if [ -z "$root" ]; then
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "Outside a Git repository. Specify --root <dir>."
fi
cd "$root" || die "Could not enter $root"
root=$(pwd -P)
rs() { "$here/rowstate.sh" --root "$root" ${state_dir:+--state-dir "$state_dir"} "$@"; }

glob=$("$here/ap-config.sh" --root "$root" "plan files") || exit 2
roadmap=docs/autopilot/roadmap.md
plans=$(for f in $glob; do
  [ "$mode" != json ] || [ "${f#./}" != "$roadmap" ] || continue
  [ -f "$f" ] && printf '%s\n' "$f"
done)

# Emit rows as TSV: ID, hold kind or -, dependencies (empty for none, ? for missing), source location, acceptance kind and text, caps, verify.
# JSON mode only needs the file, ID, checkbox or hold state and row title.
plan_rows() {
  printf '%s\n' "$plans" | while IFS= read -r f; do
    [ -n "$f" ] || continue
    awk -v file="$f" -v mode="$mode" '
    { sub(/\r$/, "") }
    FNR == 1 { sect = 0; fence = 0; while ((getline l < FILENAME) > 0) if (l ~ /^## Rows( |\r?$)/) { sect = 1; break }; close(FILENAME); insect = !sect }
    /^```/ { fence = !fence; next }
    fence { next }
    /^## / { if (sect) insect = ($0 ~ /^## Rows( |$)/); next }
    !insect { next }
    /^- \[[ x]\] / {
      s = substr($0, 7); hold = "-"
      if (match(s, /^hold-(decision|blocked)(\([^)]*\))? /)) {
        hold = substr(s, 1, RLENGTH - 1); sub(/\(.*/, "", hold); s = substr(s, RLENGTH + 1)
      }
      split(s, w, " "); id = w[1]; gsub(/\*/, "", id); sub(/[:.]$/, "", id)
      if (mode == "json") {
        sub(/^[^ \t]+[ \t]*/, "", s); sub(/ — (accept|depends|area|grade|caps|verify):.*/, "", s)
        print file "\t" id "\t" (substr($0, 4, 1) == "x" ? "done" : hold) "\t" s
        next
      }
      if (substr($0, 4, 1) == "x") { print id "\tdone"; next }
      deps = "?"; acc = "none"; atext = ""; caps = ""; qa = ""
      n = split($0, parts, " — ")
      for (i = 2; i <= n; i++) {
        p = parts[i]
        if (deps == "?" && sub(/^depends: */, "", p)) {
          gsub(/ /, "", p)
          deps = (p == "none") ? "" : p
        } else if (acc == "none" && sub(/^accept: */, "", p)) {
          acc = (p ~ /^human:/) ? "human" : (p ~ /^cost:/) ? "cost" : "command"
          atext = p
        } else if (caps == "" && sub(/^caps: */, "", p)) {
          gsub(/ +$/, "", p); caps = p
        } else if (qa == "" && sub(/^verify: */, "", p)) {
          gsub(/ +$/, "", p); qa = p
        }
      }
      gsub(/\t/, " ", atext); gsub(/\t/, " ", caps); gsub(/\t/, " ", qa)
      print id "\t" hold "\t" deps "\t" file ":" FNR "\t" acc "\t" atext "\t" caps "\t" qa
    }' "$root/$f"
  done
}
rows=$(plan_rows)
checked=$(printf '%s\n' "$rows" | awk -F'\t' '$2 == "done" {print $1}')
plan=$(printf '%s\n' "$rows" | awk -F'\t' '$2 != "done"')
is_checked() { printf '%s\n' "$checked" | grep -Fxq -- "$1"; }
field_of() { printf '%s\n' "$plan" | awk -F'\t' -v r="$1" -v k="$2" '$1 "" == r "" { print $k; found = 1; exit } END { exit found ? 0 : 1 }'; }
plan_of() {
  local h
  if is_checked "$1"; then echo done
  elif h=$(field_of "$1" 2); then
    if [ "$h" = "-" ]; then echo open; else echo "$h"; fi
  else
    echo none
  fi
}
if [ "$mode" = accept ]; then
  field_of "$ask" 5 && exit 0
  echo "No open row $ask in plan files ($glob)" >&2; exit 1
fi
if [ "$mode" = caps ] || [ "$mode" = qa ]; then
  field_of "$ask" "$([ "$mode" = caps ] && echo 7 || echo 8)" && exit 0
  echo "No open row $ask in plan files ($glob)" >&2; exit 1
fi
if [ "$mode" = acceptcmd ]; then
  k=$(field_of "$ask" 5) || { echo "No open row $ask in plan files ($glob)" >&2; exit 1; }
  [ "$k" = command ] || { echo "Row $ask has $k acceptance. A command is required." >&2; exit 1; }
  field_of "$ask" 6; exit 0
fi

prmode=$("$here/ap-config.sh" --root "$root" --optional "review env") || exit 2
[ "$prmode" = github-pr ] || prmode=""
state_dir=$(rs dir) || exit 2
state_rows=$(rs rows) || exit 2
is_state() { printf '%s\n' "$state_rows" | grep -Fxq "$1"; }
rec_of() { if is_state "$1"; then rs get "$1" status 2>/dev/null || true; fi; }
if [ "$mode" = json ]; then
  items=""
  if [ -f "$roadmap" ]; then
    items=$("$here/plan-row.sh" roadmap --items < "$roadmap") || exit 2
  fi
  records() {
    local id status
    while IFS= read -r id; do
      [ -n "$id" ] || continue
      status=$(rs get "$id" status 2>/dev/null) || continue
      printf '%s\t%s\n' "$id" "$status"
    done <<< "$state_rows"
  }
  # Use files, because a Windows jq cannot open process substitutions.
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/ap-status.XXXXXX") || die "Could not create a temporary directory"
  trap 'rm -rf "$tmp"' EXIT
  printf '%s\n' "$plans" > "$tmp/plans"; printf '%s\n' "$items" > "$tmp/items"; records > "$tmp/records"
  jq -Rn --rawfile plans "$tmp/plans" --rawfile items "$tmp/items" --rawfile records "$tmp/records" '
    def lines: split("\n") | map(select(length > 0));
    def counts($rows): {done: ($rows | map(select(.state == "done")) | length), total: ($rows | length)};
    ($records | lines | map(split("\t") | {key: .[0], value: .[1]}) | from_entries) as $status
    | [inputs | select(length > 0) | split("\t")
        | {file: .[0], id: .[1], title: (.[3:] | join("\t")),
           state: (if .[2] == "done" then "done" else "open" end),
           status: ($status[.[1]] // (if .[2] == "-" then "open" else .[2] end))}]
      | group_by(.file) | map({key: .[0].file, value: map(del(.file))}) | from_entries as $rows
    | ($plans | lines | map(. as $file | ($rows[$file] // []) as $r
        | {file: $file, rows: $r} + counts($r))) as $plans
    | ($plans | map({key: .file, value: .}) | from_entries) as $by_file
    | ($items | lines | map(split("\t") | .[1] as $file
        | {checked: (.[0] == "x"), file: $file, title: (.[2:] | join("\t")),
           plan: $by_file[$file], done: ($by_file[$file].done // 0), total: ($by_file[$file].total // 0)})) as $roadmap
    | ($roadmap | map({key: .file, value: true}) | from_entries) as $linked
    | {roadmap: $roadmap, plans: ($plans | map(select($linked[.file] | not)))}
  ' <<< "$rows" || exit 2
  exit 0
fi
if [ -z "$target" ]; then
  target=$(git worktree list --porcelain | awk '/^worktree /{n++} n==1 && /^branch /{sub("refs/heads/","",$2); print $2; exit}')
  [ -n "$target" ] || die "Main worktree HEAD is detached. Specify the target branch with --target."
fi
git rev-parse --verify -q "refs/heads/$target" >/dev/null || die "Target branch $target is missing"
# Read target-side Row: trailers once to identify dependencies closed by a merge.
row_trailers=""; have_trailers=0
closed_known() {
  is_checked "$1" && return 0
  case "$(rec_of "$1")" in done|cancelled) return 0 ;; esac
  if [ "$have_trailers" = 0 ]; then
    row_trailers=$(git log --format='%(trailers:key=Row,valueonly)' "refs/heads/$target" 2>/dev/null | sed '/^$/d')
    have_trailers=1
  fi
  printf '%s\n' "$row_trailers" | grep -Fxq "$1"
}
can_start() {
  local h deps d open="" unknown="" rec
  h=$(field_of "$1" 2) || { echo "No open row $1 in plan files ($glob)"; return 1; }
  [ "$h" = "-" ] || { echo "Row $1 is $h. Remove the hold prefix before starting it."; return 1; }
  rec=$(rec_of "$1")
  case "$rec" in done|cancelled) echo "Row $1 is recorded as $rec but remains in the plan. Check the closed row."; return 1 ;; esac
  deps=$(field_of "$1" 3)
  [ "$deps" != "?" ] || { echo "Row $1 is missing — depends: <ID, …|none>"; return 1; }
  for d in $(printf '%s' "$deps" | tr ',' ' '); do
    if field_of "$d" 1 >/dev/null; then open="$open $d"
    elif ! closed_known "$d"; then unknown="$unknown $d"; fi
  done
  [ -z "$open" ] || { echo "Row $1 has dependencies still open:$open"; return 1; }
  [ -z "$unknown" ] || { echo "Row $1 has unknown dependencies:$unknown. Check the depends field. There is no open row, done or cancelled record, or Row: trailer on $target."; return 1; }
  return 0
}
if [ "$mode" = can ]; then
  why=$(can_start "$ask") && exit 0
  echo "$why"; exit 1
fi

if [ "$mode" = next ]; then
  got=0; blocked=""
  for id in $(printf '%s\n' "$plan" | cut -f1); do
    if ! why=$(can_start "$id"); then blocked="$blocked- $why"$'\n'; continue; fi
    rec=$(rec_of "$id")
    case "$rec" in in-progress|"merge-pending"|"pr-pending") blocked="$blocked- Row $id is already $rec"$'\n'; continue ;; esac
    case "$prmode:$rec" in github-pr:hold-*) blocked="$blocked- Row $id is recorded as $rec (PR mode stores holds in row state)"$'\n'; continue ;; esac
    printf '%s\n' "$id"; got=1
  done
  [ "$got" -eq 1 ] && exit 0
  { echo "No runnable rows:"; printf '%s' "${blocked:-- No open rows}"$'\n'; } >&2
  exit 1
fi

pattern=$("$here/ap-config.sh" --root "$root" "branch") || exit 2
# Compare physical shell paths, because Git for Windows prints C:/ paths.
wt_list=$(git worktree list --porcelain | awk '/^worktree /{print substr($0,10)}' | while IFS= read -r wt; do (cd "$wt" 2>/dev/null && pwd -P); done)

branch_of() {
  local b
  if is_state "$1" && b=$(rs get "$1" branch 2>/dev/null); then printf '%s\n' "$b"; return; fi
  printf '%s\n' "${pattern//\{row\}/$1}"
}
pre="${pattern%%\{row\}*}"; suf="${pattern#*\{row\}}"
branch_rows() {
  local b id
  git for-each-ref --format='%(refname:short)' refs/heads | while IFS= read -r b; do
    case "$b" in "$pre"*"$suf") id="${b#"$pre"}"; id="${id%"$suf"}"; [ -z "$id" ] || printf '%s\n' "$id" ;; esac
  done
}

ids=$( { printf '%s\n' "$state_rows"; branch_rows; } | sort -u | grep -v '^$' )

rows_out=""; problems=""; nprob=0; probs=""
# alive <pid> checks for a live dispatch.sh or ap-run.sh, excluding recycled PIDs. Git Bash has no ps -o but has /proc.
alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null && { ps -o command= -p "$1" 2>/dev/null || tr '\0' ' ' < "/proc/$1/cmdline"; } 2>/dev/null | grep -qE '(ap-run|dispatch)\.sh'; }
add() { if [ -n "$probs" ]; then probs="$probs; $1"; else probs="$1"; fi; }
while IFS= read -r id; do
  [ -n "$id" ] || continue
  rec=""; plst=$(plan_of "$id")
  have=false; if is_state "$id"; then have=true; fi
  br=$(branch_of "$id"); tip=""; bstate="missing"
  if git rev-parse --verify -q "refs/heads/$br" >/dev/null; then
    tip=$(git rev-parse "refs/heads/$br")
    bstate="present"
    # A branch counts as merged when its tip is in the target and differs from its recorded base. Without base, merge status is unknown.
    start=""; if [ "$have" = true ]; then start=$(rs get "$id" base 2>/dev/null || true); fi
    if [ -n "$start" ]; then start=$(git rev-parse "$start^{commit}" 2>/dev/null || true); fi
    if git merge-base --is-ancestor "$tip" "refs/heads/$target"; then
      if [ -z "$start" ]; then bstate="ancestor (base unknown)"
      elif [ "$tip" = "$start" ]; then bstate="base"
      else bstate="merged"; fi
    fi
  fi
  wt=""; pidcol="-"; own=""; probs=""; cut=""
  if [ "$have" = true ]; then
    rec=$(rs get "$id" status 2>/dev/null || true)
    sp=$(rs check "$id" 2>&1) || while IFS= read -r l; do if [ -n "$l" ]; then add "Record: $l"; fi; done <<EOF
$sp
EOF
    wt=$(rs get "$id" worktree 2>/dev/null || true)
    pid=$(rs get "$id" pid 2>/dev/null || true)
    if [ -n "$pid" ]; then
      if alive "$pid"; then pidcol="$pid alive"; else pidcol="$pid missing"; fi
    elif at=$(rs get "$id" agent_at 2>/dev/null); then pidcol="Claude sent $at"
    elif rs get "$id" pending >/dev/null 2>&1; then pidcol="Claude pending"
    fi
    case "$rec" in
      in-progress|"merge-pending"|"pr-pending") okp="open" ;;
      done|cancelled) okp="none"; [ "$plst" != done ] || okp=done ;;
      hold-*) okp="$rec"; if [ -n "$prmode" ] && [ "$plst" = open ]; then okp="open"; fi ;;
      *) okp="" ;;
    esac
    if [ -n "$okp" ] && [ "$okp" != "$plst" ]; then
      case "$okp" in
        open) add "Record is $rec but the plan row is $plst. The plan needs an open row without a hold." ;;
        none) add "Record is $rec but the plan row is still $plst. Remove the completed row from the open list by checking it." ;;
        *) add "Record is $rec but the plan row is $plst. The hold must match." ;;
      esac
    fi
    case "$rec" in
      in-progress|"merge-pending"|"pr-pending")
        if [ "$bstate" = "missing" ]; then add "Missing branch ($br)"; fi
        if [ "$bstate" = "merged" ]; then
          if [ "$rec" = "pr-pending" ]; then add "PR merged into $target. Run pr-row.sh sync to record completion."
          else add "Branch already merged into $target but is still recorded as $rec"; fi
        fi
        if [ -n "$wt" ]; then
          if [ ! -d "$wt" ]; then add "Missing worktree ($wt)"
          else
            wtreal=$(cd "$wt" && pwd -P)
            printf '%s\n' "$wt_list" | grep -Fxq "$wtreal" || add "Worktree $wt is not registered with Git"
          fi
        fi
        if [ "$rec" = "in-progress" ]; then
          intr=$(rs get "$id" interrupted 2>/dev/null || true)
          if [ -n "$pid" ] && ! alive "$pid"; then cut="PID $pid is not running"
          elif [ -n "$intr" ] && ! alive "$pid"; then cut="$intr"; fi
          if [ -n "$cut" ]; then
            sess=$(rs get "$id" session 2>/dev/null || true)
            add "Interrupted ($cut): executor $(rs get "$id" executor 2>/dev/null || echo ?) did not finish. Its slot is free. To resume, use dispatch.sh $id --fix <instructions> with a note to finish the interrupted work$(if [ -n "$sess" ]; then echo " (reuses session $sess)"; else echo " (without a recorded session, hands remaining work to a new executor)"; fi)"
          fi
        fi
        ;;
    esac
    if [ "$rec" = "merge-pending" ] && [ -n "$tip" ]; then
      h=$(rs get "$id" head 2>/dev/null || true)
      if [ -n "$h" ] && [ "$(git rev-parse "$h^{commit}" 2>/dev/null || echo "?")" != "$tip" ]; then add "Recorded head (${h:0:8}) differs from the branch tip (${tip:0:8})"; fi
    fi
    case "$rec" in
      done) if [ "$bstate" = "present" ]; then add "Row is done but branch $br has not merged"; fi ;;
      hold-blocked) if [ "$bstate" = "missing" ]; then add "No branch to preserve for hold-blocked ($br)"; fi ;;
    esac
  elif [ "$bstate" != "missing" ]; then
    own="Unrecorded branch (informational)"
  fi
  tshort="-"; if [ -n "$tip" ]; then tshort="${tip:0:8}"; fi
  verdict="ok"
  if [ -n "$probs" ]; then verdict="inconsistent"; [ -z "$cut" ] || verdict="interrupted"; nprob=$((nprob+1)); problems="$problems$id: $probs"$'\n'
  elif [ -n "$own" ]; then verdict="$own"; fi
  rows_out="$rows_out$id"$'\t'"$plst"$'\t'"${rec:--}"$'\t'"$bstate"$'\t'"$tshort"$'\t'"${wt:--}"$'\t'"$pidcol"$'\t'"$verdict"$'\n'
done <<EOF
$ids
EOF

summary=$(printf '%s\n' "$rows" | awk -F'\t' 'NF { k = ($2 == "-") ? "open" : ($2 == "done" ? "done" : "held"); n[k]++ } END { for (k in n) printf "%s %d  ", k, n[k] }')
echo "Target branch: $target / State directory: $state_dir"
echo "Plan rows: ${summary:-none} (table lists recorded rows and row branches; use --next for runnable rows)"
{ printf 'Row\tPlan\tRecord\tBranch\tHead\tWorktree\tPID\tResult\n'; printf '%s' "$rows_out"; } | sed $'s/\t/  /g'
if [ "$nprob" -gt 0 ]; then
  echo "Inconsistent rows: $nprob"
  printf '%s' "$problems" | sed 's/^/  /'
  exit 10
fi
exit 0
}

main "$@"; exit
