#!/bin/bash
# Schema and read/write helper for machine state in <main repository>/.autopilot/rows/<row>.json (gitignored).
# Plans contain open, held or removed rows. This file defines machine state. ap-status.sh compares the two.
#   rowstate.sh [--root <dir>] [--state-dir <dir>] <command> ...
#     dir                         Print the state directory (default .autopilot/rows in the main worktree).
#     migrate-status [--dry-run]  Migrate legacy status values (migrate-en.sh).
#     fields                      Show each schema field, type, writer and meaning.
#     rows                        Print one recorded row ID per line.
#     exists <row>                Exit 0 if present, 1 otherwise.
#     get <row> <field>           Print the value, or exit 1 for missing or null.
#     set <row> <field=value>...  Validate and atomically write state, creating it if needed. Exit 2 on invalid input.
#                                 Setting reviews also records the current worktree tree as reviewed_tree, including uncommitted
#                                 and untracked changes except ignored files. merge-row.sh checks that tree against the head.
#     begin <row> <field=value>... Use the supplied fields for a new dispatch attempt (start, delegation or handoff). Keep row and folded.
#                                 Prior head, reviews, check_fails, session, pending and other attempt fields are cleared.
#     unset <row> <field>...       Remove fields such as a finished pid or old session. Keep row and folded.
#     fold <row> <from> <to>       Append stdin lines of folded commits to .folded (changeset.sh).
#     check <row>                 Print one schema or required-field issue per line. Exit 10 if any issues are found.
# Write to a temporary file in the same directory and rename it into place. spec defines the schema.
main() {
set -u
die() { echo "rowstate: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq is required"

# spec prints field<TAB>type<TAB>writer<TAB>meaning. Types include str, sha, int, time, path, status, grade and list.
spec() {
  printf '%s\t%s\t%s\t%s\n' \
    row      str    "rowstate (creation)"      "Row ID matching the filename" \
    status   status "Main agent, merge-row.sh, pr-row.sh" "State: in-progress, merge-pending, pr-pending (awaiting PR review), done, hold-decision, hold-blocked, cancelled" \
    branch   str    "dispatch.sh"              "Row branch name" \
    worktree path   "dispatch.sh"              "Absolute path to the row worktree" \
    base     sha    "dispatch.sh"              "Commit the row started from" \
    head     sha    "Main agent (merge-pending)" "Branch tip at that transition" \
    red      sha    "Earlier versions"         "Compatibility field for existing row state files" \
    grade    str    "dispatch.sh"              "Plan row grade" \
    model    str    "dispatch.sh"              "Executor model" \
    reviewer_model str "Main agent"           "Reviewer model, if known" \
    rework_count int "dispatch.sh"             "Number of --fix delegations for the row, including handoffs" \
    executor str    "dispatch.sh"              "Executor name" \
    pid      int    "dispatch.sh"              "Active PID: dispatch.sh during reservation, then ap-run.sh. Cleared on exit; absent for Claude subagents." \
    pid_start str   "dispatch.sh"              "PID start time (LC_ALL=C ps -o lstart=). abort-row.sh checks for PID reuse. Set and cleared with pid." \
    session  str    "dispatch.sh"              "Executor session ID for resume" \
    pending  path   "dispatch.sh"              "Run directory for Claude (exit 20), pending prompt.md delivery. dispatch.sh --sent clears it." \
    pending_sha str "dispatch.sh"              "SHA-256 of pending prompt.md without trailing newlines. claude-hook.sh checks the Agent or SendMessage prompt." \
    agent_at time   "dispatch.sh --sent"       "Time the main agent sent the Claude prompt. Reserves Claude until row-check.sh, pr-row.sh submit or abort-row.sh clears it." \
    interrupted str "dispatch.sh (on signal)"  "Reason and time for a signal-interrupted run. ap-status.sh reports it. The next dispatch clears it." \
    started_at time "dispatch.sh"              "Run start time (UTC, YYYY-MM-DDTHH:MM:SSZ)" \
    reviews  int    "Main agent (after self-review)" "Recorded self-review pass count. The merge gate uses verdict." \
    reviewed_tree sha "rowstate (when setting reviews)" "Worktree tree when reviews was set, including uncommitted changes. Computed by rowstate." \
    verdict  path   "verdict.sh finalize"      "Final review verdict. A positive merge review level requires PASS for the tree being merged." \
    review_fails int "verdict.sh"              "Consecutive review FAIL count. PASS resets it. ERROR or ESCALATE leaves it unchanged. The circuit breaker exits 12." \
    check_fails int "row-check.sh"             "Consecutive check failure count. Passing checks reset it. The circuit breaker exits 12." \
    pr       int    "pr-row.sh submit"         "Row PR number, reused after rework or update" \
    pr_head  sha    "pr-row.sh submit"         "Last pushed head. Count only verdict comments for that head." \
    pr_verdict str  "pr-row.sh wait"           "Last handled review verdict (PASS, FAIL, ESCALATE or ERROR)" \
    pr_comment str  "pr-row.sh wait"           "Last handled verdict comment ID, used for deduplication" \
    review_errors int "pr-row.sh wait"         "Consecutive review ERROR count. Other verdicts reset it. Two errors exit 13 (hold-blocked for the review environment)." \
    pr_merged sha   "pr-row.sh (on merge)"     "GitHub merge commit" \
    folded   list   "changeset.sh"             "Append-only record of executor commits folded into the changeset"
}
# required <status> prints required fields for that status, separated by spaces.
required() {
  case "$1" in
    in-progress) echo "branch worktree base executor started_at" ;;
    "merge-pending") echo "branch worktree base executor started_at head" ;;
    "pr-pending") echo "branch worktree base executor started_at head pr pr_head" ;;
    *) echo "" ;;
  esac
}

ftype() { spec | awk -F'\t' -v f="$1" '$1 == f { print $2; found = 1 } END { exit found ? 0 : 1 }'; }

# valid_value <type> <value>
valid_value() {
  case "$1" in
    grade) case "$2" in high|mid|low) return 0 ;; *) return 1 ;; esac ;;
    str|path) [ -n "$2" ] ;;
    sha) printf '%s' "$2" | grep -Eq '^[0-9a-f]{7,40}$' ;;
    int) printf '%s' "$2" | grep -Eq '^[0-9]+$' ;;
    time) printf '%s' "$2" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' ;;
    status) case "$2" in in-progress|"merge-pending"|"pr-pending"|done|hold-decision|hold-blocked|cancelled) return 0 ;; *) return 1 ;; esac ;;
    *) return 1 ;;
  esac
}

root=""; state_dir=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root requires a directory"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir requires a directory"; state_dir="$2"; shift 2 ;;
    *) break ;;
  esac
done
[ $# -ge 1 ] || die "Usage: rowstate.sh [--root <dir>] [--state-dir <dir>] dir|migrate-status|fields|rows|exists|get|set|begin|unset|fold|check ..."
cmd="$1"; shift

if [ -z "$state_dir" ] && [ "$cmd" != fields ]; then
  main_wt=$(git -C "${root:-.}" worktree list --porcelain 2>/dev/null | awk '/^worktree /{print substr($0,10); exit}')
  [ -n "$main_wt" ] || die "Outside a Git repository. Specify --root or --state-dir."
  state_dir="$main_wt/.autopilot/rows"
fi

# file_of <row> rejects row IDs with path components.
file_of() {
  case "$1" in ""|*/*|.*) die "Invalid row ID: '$1'" ;; esac
  printf '%s/%s.json' "$state_dir" "$1"
}
# worktree_tree <worktree> computes a tree including uncommitted and untracked changes, excluding ignored files, without changing the index.
# cp -p preserves index mtime so Git can detect changes written in the same second and with the same file size as the previous index write.
worktree_tree() {
  local idx src rc
  idx=$(mktemp "${TMPDIR:-/tmp}/rowstate-idx.XXXXXX") || return 1
  src=$(git -C "$1" rev-parse --path-format=absolute --git-path index 2>/dev/null) || { rm -f "$idx"; return 1; }
  if [ -f "$src" ]; then cp -p "$src" "$idx"; else rm -f "$idx"; fi
  GIT_INDEX_FILE="$idx" git -C "$1" add -A . >/dev/null 2>&1 && GIT_INDEX_FILE="$idx" git -C "$1" write-tree; rc=$?
  rm -f "$idx"
  return "$rc"
}
# atomic <file> <jq arguments...> writes a temporary file and renames it into place.
atomic() {
  local f="$1" tmp; shift
  mkdir -p "$state_dir" || die "Could not create $state_dir"
  tmp=$(mktemp "$f.tmp.XXXXXX") || die "Could not create a temporary file"
  if "$@" > "$tmp" && mv "$tmp" "$f"; then return 0; fi
  rm -f "$tmp"; die "Could not write $f"
}

legacy='{"진행":"in-progress","PR 대기":"pr-pending","병합 대기":"merge-pending",
         "완료":"done","보류-결정":"hold-decision","보류-막힘":"hold-blocked","취소":"cancelled"}'

# Stop before emitting values or row lists so callers can distinguish a legacy status from a missing field.
guard='if type == "object" and (.status | type == "string") and $map[.status] then
         "rowstate: Legacy row state found. Run migrate-en.sh. (\(input_filename))\n" | halt_error(2)
       else . end'
files=()
case "$cmd" in
  dir|rows)
    for f in "$state_dir"/*.json; do [ ! -f "$f" ] || files+=("$f"); done ;;
  exists|set|begin|unset|fold|check)
    f=$(file_of "${1:-}") || exit 2
    [ ! -f "$f" ] || files+=("$f") ;;
esac
if [ "${#files[@]}" -gt 0 ]; then
  jq --argjson map "$legacy" "$guard | empty" "${files[@]}" || {
    rc=$?
    if [ "$cmd" = check ] && [ "$rc" != 2 ]; then echo "Expected a JSON object"; exit 10; fi
    exit 2
  }
fi

case "$cmd" in
  migrate-status)
    [ $# -eq 0 ] || { [ $# -eq 1 ] && [ "$1" = --dry-run ]; } || die "Usage: migrate-status [--dry-run]"
    for f in "$state_dir"/*.json; do
      [ -f "$f" ] || continue
      [ ! -L "$f" ] || die "$f"
      change=$(jq -r --argjson map "$legacy" '
        select(.status | type == "string") | select($map[.status]) | [.status, $map[.status]] | @tsv' "$f") || exit 2
      [ -n "$change" ] || continue
      IFS=$'\t' read -r before after <<< "$change"
      if [ $# -eq 1 ]; then
        row=${f##*/}; printf '%s: %s -> %s\n' "${row%.json}" "$before" "$after"
      else
        atomic "$f" jq --arg before "$before" --arg after "$after" 'if .status == $before then .status = $after else error("status") end' "$f"
      fi
    done ;;
  dir) printf '%s\n' "$state_dir" ;;
  fields) spec | awk -F'\t' '{ printf "%-10s %-7s %-34s %s\n", $1, $2, $3, $4 }' ;;
  rows)
    if [ "${#files[@]}" -gt 0 ]; then for f in "${files[@]}"; do basename "$f" .json; done; fi
    exit 0 ;;
  exists) [ $# -eq 1 ] || die "Usage: exists <row>"; [ -f "$(file_of "$1")" ] ;;
  get)
    [ $# -eq 2 ] || die "Usage: get <row> <field>"
    ftype "$2" >/dev/null || die "Unknown schema field $2"
    f=$(file_of "$1"); [ -f "$f" ] || exit 1
    v=$(jq -er --argjson map "$legacy" --arg k "$2" "$guard | "'.[$k] | select(. != null) | if type == "array" then tojson else tostring end' "$f") || { [ "$?" != 2 ] || exit 2; exit 1; }
    printf '%s\n' "$v" ;;
  set|begin)
    [ $# -ge 2 ] || die "Usage: $cmd <row> <field=value>..."
    row="$1"; shift; f=$(file_of "$row")
    if [ -f "$f" ]; then jq -e 'type == "object"' "$f" >/dev/null 2>&1 || die "Expected a JSON object in $f"; fi
    if [ "$cmd" = begin ]; then expr='{row: .row} + (if .folded then {folded: .folded} else {} end)'; else expr='.'; fi
    args=(); n=0; wt_rec=""; reviewing=0
    [ ! -f "$f" ] || wt_rec=$(jq -r '.worktree // empty' "$f")
    for kv in "$@"; do
      k="${kv%%=*}"; v="${kv#*=}"
      [ "$k" != "$kv" ] || die "Expected field=value: $kv"
      t=$(ftype "$k") || die "Unknown schema field $k (rowstate.sh fields)"
      [ "$t" != list ] || die "Use fold to write $k"
      [ "$k" != row ] || die "The filename defines row"
      [ "$k" != reviewed_tree ] || die "Set reviews to compute reviewed_tree from the row worktree. Direct writes are forbidden."
      [ "$k" != grade ] || t=grade
      valid_value "$t" "$v" || die "Field $k value '$v' does not match type $t"
      case "$k" in reviews) reviewing=1 ;; worktree) wt_rec="$v" ;; esac
      n=$((n+1))
      if [ "$t" = int ]; then args+=(--argjson "v$n" "$v"); else args+=(--arg "v$n" "$v"); fi
      expr="$expr | .[\"$k\"] = \$v$n"
    done
    if [ "$reviewing" = 1 ]; then
      [ -n "$wt_rec" ] && [ -d "$wt_rec" ] || die "Setting reviews requires a recorded worktree to compute the reviewed tree"
      tree=$(worktree_tree "$wt_rec") || die "Could not read the tree of worktree $wt_rec"
      n=$((n+1)); args+=(--arg "v$n" "$tree"); expr="$expr | .reviewed_tree = \$v$n"
    fi
    if [ -f "$f" ]; then
      atomic "$f" jq "${args[@]}" "$expr" "$f"
    else
      atomic "$f" jq -n --arg row "$row" "${args[@]}" "{row: \$row} | $expr"
    fi ;;
  unset)
    [ $# -ge 2 ] || die "Usage: unset <row> <field>..."
    row="$1"; shift; f=$(file_of "$row"); [ -f "$f" ] || die "State file $f is missing"
    for k in "$@"; do
      ftype "$k" >/dev/null || die "Unknown schema field $k (rowstate.sh fields)"
      case "$k" in row|folded) die "Cannot unset $k" ;; esac
    done
    atomic "$f" jq 'reduce $ARGS.positional[] as $k (.; del(.[$k]))' "$f" --args "$@" ;;
  fold)
    [ $# -eq 3 ] || die "Usage: fold <row> <from> <to> (stdin: commit lines)"
    f=$(file_of "$1"); [ -f "$f" ] || die "State file $f is missing"
    commits=$(jq -Rn '[inputs | select(length > 0)]')
    atomic "$f" jq --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg from "$2" --arg to "$3" --argjson commits "$commits" \
      '.folded = ((.folded // []) + [{at: $at, from: $from, to: $to, commits: $commits}])' "$f" ;;
  check)
    [ $# -eq 1 ] || die "Usage: check <row>"
    f=$(file_of "$1"); [ -f "$f" ] || die "State file $f is missing"
    jq -e 'type == "object"' "$f" >/dev/null 2>&1 || { echo "Expected a JSON object"; exit 10; }
    probs=""
    add() { probs="$probs$1"$'\n'; }
    [ "$(jq -r '.row // ""' "$f")" = "$1" ] || add "row does not match filename ($1)"
    for k in $(jq -r 'keys[]' "$f"); do
      t=$(ftype "$k") || { add "Unknown schema field $k"; continue; }
      [ "$t" != list ] || continue
      v=$(jq -r --arg k "$k" '.[$k] | tostring' "$f")
      valid_value "$t" "$v" || add "Field $k value '$v' does not match type $t"
    done
    st=$(jq -r '.status // ""' "$f")
    if [ -z "$st" ]; then add "status is missing"; else
      for k in $(required "$st"); do
        jq -e --arg k "$k" 'has($k) and .[$k] != null' "$f" >/dev/null || add "Status $st requires $k"
      done
    fi
    [ -z "$probs" ] && exit 0
    printf '%s' "$probs"; exit 10 ;;
  *) die "Unknown command $cmd" ;;
esac
}

main "$@"; exit
