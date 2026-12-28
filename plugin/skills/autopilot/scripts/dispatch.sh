#!/bin/bash
# Dispatch handles new assignments, resumption, fixes and handovers (D3 and E2).
#   dispatch.sh [options] <row> [--resume <session>] [--fix <instructions file>]
#   --root <dir>         Row worktree (default current Git root), where the executor runs. Read settings and brief sources
#                        from the main worktree on the target branch so target-side plan and caution updates are visible.
#   --start <dir>       Create a row branch from the target tip using the configured "branch" pattern, and create its worktree.
#                        --root may be anywhere in the repository. Reject existing branches, directories or active row states.
#                        Resolve the brief, grade, preflight, parallel limits and executor using the target checkout first.
#                        Create the worktree under the dispatch lock only after those checks. Immediately record branch, worktree and base.
#                        On failure or interruption before recording state, remove the worktree and branch. Start fresh state for reopened rows.
#                        --dry-run previews without creating anything.
#   --state-dir <dir>    Row state directory (default rowstate.sh dir). Store logs in adjacent runs/<row>/.
#   --brief <file>       Use a brief from brief.sh with row-specific instructions appended. Verify every recorded source hash.
#                        Compare the brief.sh hash to this installation's script, regardless of the path recorded in the brief.
#                        Regenerate the brief when that hash is absent or stale.
#                        Without --brief, build a fresh brief from the sources.
#   --fix <file>         Resume the recorded executor session when available unless --skip forces a handover.
#                        A handover picks a new executor and passes it the remaining changes on the base commit.
#   --resume <session>   Continue that recorded executor session.
#   --skip <executor>    Exclude an executor when picking a new one. Repeatable. Do not resume the recorded session.
#   --grade high|mid|low Use only if the row has no grade. An omitted low model falls back to mid.
#   --quota-json <file>  Read test quota JSON instead of running python3 -I scripts/agent-quota.py.
#   --dry-run            Print dispatch mode, executor, model, command and full prompt. Launch and write nothing, then exit 0.
#   --new-run            Start a new autopilot run: clear the ledger of rows dispatched this run (run-rows beside the state directory) and exit 0.
#                        "max rows" counts new rows in that ledger. Handovers and resumes neither count nor wait for it.
#   --sent <run directory> [--session <id>]
#                        After Claude's exit 20 handoff, record that the main agent sent the prompt and optionally store the agent ID.
#                        Save the brief for caution diffs at resume. Shell dispatch records this automatically after launch.
# New assignments and handovers require an open, unheld row whose dependencies are recorded as closed (ap-status.sh --can-start).
#   With "parallel" off or "max parallel" reached, defer new assignments while that many other rows are in-progress,
#   merge-pending or pr-pending (exit 31). "parallel" off means a limit of 1.
#   With "max rows" reached, refuse a new row not yet in the run ledger (exit 32).
#   A resumed attempt bypasses these eligibility checks. A configured preflight runs in the worktree (main worktree for --start), except for previews.
# Send the full brief. On resume, add a reread notice and active cautions added since the last send. Append --fix instructions when supplied.
#   The prompt must pass brief.sh --check before send.
# Consider model-table tools whose cell for the row's grade is enabled. Prefer higher weekly_remaining_pct and pick the first eligible, unoccupied executor.
#   Break ties by model table order. Tools without a quota reading go last.
#   With "quota unknown" hold, a tool whose reading is unmetered (no reader or no quota data) is ineligible.
#   Skip tools whose model for the row grade is gone. Dry runs use cached model listings only.
# An executor is occupied when another row has a live dispatch.sh or ap-run.sh PID,
#   or when an in-progress Claude row has a pending send or agent_at marker within "time limit".
#   A Claude send older than the time limit counts as interrupted and releases the slot.
#   Checking, review, rework waiting, PR waiting and interrupted rows do not occupy an executor. --fix reserves it again when needed.
# Hold the global dispatch.lock beside the state directory from selection through reservation.
# Shell executors run in the row worktree under ap-run.sh with the configured "time limit". Wait for their exit.
#   Set core.hooksPath to executor-githooks via GIT_CONFIG_PARAMETERS to prevent commits, merges and pushes (E2).
#   AUTOPILOT_GIT_COMMON_DIR limits those hooks to this repository, leaving temporary test repositories alone.
#   Also rewrite pushes to this repository and its remotes to a blocked URL with pushInsteadOf,
#   or insteadOf for remotes with a dedicated pushurl. These measures prevent accidental writes.
#   changeset.sh and the merge-row stamp check detect deliberate bypasses.
#   Use GIT_CONFIG_PARAMETERS rather than GIT_CONFIG_COUNT/KEY/VALUE because Codex removes variables with KEY in their name.
#   On TERM, INT or HUP, stop ap-run.sh and its process group and record the signal, timestamp and any recovered executor session.
#   ap-status.sh shows the interrupted row; dispatch.sh <row> --fix <instructions> can continue the same session.
#   AUTOPILOT_EXECUTOR and AUTOPILOT_ROW let project checks recognize executor runs.
#   Templates with {cache} get a tool cache directory for the row, runs/<row>/cache, kept across its runs until the row finishes or is aborted.
# Record status, branch, worktree, base, executor and started_at. Store pid while running and session on completion.
#   Use rowstate.sh begin for a new attempt so earlier head, reviews, check_fails, session and pending fields are cleared.
#   Keep the original base for changeset.sh to detect executor commits.
# A shell executor has finished when the last line of its final text is the completion marker that brief.sh asks for.
#   If a run exits 0 without the marker and reports refused actions, resume its session once with a prompt naming them.
#   The resumed run gets its own <timestamp>-<executor>-resume directory and a full "time limit".
# After any shell run, list the commands its final text marks with ALICE_NOT_RUN. They do not change the exit code.
# Exit 0 when the executor exits 0 and has finished.
#      1 for executor failure (including timeout 142) or a run without the completion marker, after any resume.
#        Report the reason and the refused commands or paths if available.
#      2 for usage, configuration, preflight, brief, branch, lock or dispatch state errors.
#        This includes a row already running or unable to start, no executor enabled for the row's grade,
#        a recorded executor disabled for that grade, or all quota-eligible models being gone.
#      20 for Claude. The main agent sends the prompt via Agent (or SendMessage on resume), then calls dispatch.sh <row> --sent <run directory>.
#         Store pending and pending_sha for claude-hook.sh to compare the prompt hash, excluding trailing newline, before send.
#         --sent clears those fields.
#      30 when no executor passes the quota gate. Print recheck_at for later eligibility.
#      31 when eligible executors or the saved executor are busy, or when serial execution is already occupied.
#         Retry the same command after another row finishes.
#      32 when "max rows" new rows were already dispatched this run. Stop dispatching, let active rows finish and report.
#         Row state and the ledger are unchanged.
#      128 + signal number when dispatch stops the execution in response to a signal.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
skill=$(cd "$here/.." && pwd -P)
die() { echo "dispatch: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq is required"

root=""; state_dir=""; brief_in=""; fix=""; resume=""; skips=" "; grade=""; quota_json=""; dry=0; row=""; sent=""; sent_sess=""; start_dir=""; new_run=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root|--state-dir|--brief|--fix|--resume|--skip|--grade|--quota-json|--sent|--session|--start)
      [ $# -ge 2 ] || die "$1 requires a value"
      case "$1" in
        --root) root="$2" ;; --state-dir) state_dir="$2" ;; --brief) brief_in="$2" ;; --fix) fix="$2" ;;
        --resume) resume="$2" ;; --skip) skips="$skips$2 " ;; --grade) grade="$2" ;; --quota-json) quota_json="$2" ;;
        --sent) sent="$2" ;; --session) sent_sess="$2" ;; --start) start_dir="$2" ;;
      esac
      shift 2 ;;
    --dry-run) dry=1; shift ;;
    --new-run) new_run=1; shift ;;
    -*) die "Unknown option $1" ;;
    *) [ -z "$row" ] || die "Specify one row"; row="$1"; shift ;;
  esac
done
[ "$new_run" -eq 0 ] || [ -z "$row" ] || die "--new-run takes no row"
[ -n "$row" ] || [ "$new_run" -eq 1 ] || die "Usage: dispatch.sh [options] <row> [--resume <session>] [--fix <instructions file>] | --new-run"
case "$row" in */*|.*) die "Invalid row ID: '$row'" ;; esac
case "$grade" in ""|high|mid|low) ;; *) die "--grade requires high, mid or low" ;; esac
[ -z "$resume" ] || [ "$skips" = " " ] || die "--resume cannot be combined with --skip"
[ -z "$sent_sess" ] || [ -n "$sent" ] || die "--session requires --sent"
[ -z "$fix" ] || [ -f "$fix" ] || die "Fix instructions file $fix is missing"
[ -z "$start_dir" ] || { [ -z "$resume" ] && [ -z "$fix" ] && [ -z "$sent" ]; } || die "--start is for a new row and cannot be combined with --resume, --fix or --sent"
if [ -z "$root" ]; then
  root=$(git rev-parse --show-toplevel 2>/dev/null) || die "Outside a Git repository. Specify --root <dir>."
fi
root=$(cd "$root" && pwd -P) || die "Could not enter $root"
rs() { "$here/rowstate.sh" --root "$root" ${state_dir:+--state-dir "$state_dir"} "$@"; }
cfg() { "$here/ap-config.sh" --root "$main_wt" "$@"; }
state_dir=$(rs dir) || exit 2
. "$here/aplock.sh"
main_wt=$(git -C "$root" worktree list --porcelain | awk '/^worktree /{ print substr($0, 10); exit }')
[ -n "$main_wt" ] || die "Could not find the main worktree"
runs="$(dirname "$state_dir")/runs/$row"
cache="$runs/cache"
hooks="$skill/executor-githooks"
lock="$(dirname "$state_dir")/dispatch.lock"
ledger="$(dirname "$state_dir")/run-rows"
if [ "$new_run" -eq 1 ]; then
  rm -f "$ledger" || die "Could not clear $ledger"
  echo "dispatch: Started a new run. max rows counts rows dispatched from now on."
  exit 0
fi

if [ -n "$sent" ]; then
  sent_dir=$(cd "$sent" 2>/dev/null && pwd -P) || die "Run directory $sent is missing"
  runs_p=$(cd "$runs" 2>/dev/null && pwd -P) || die "Run log directory for row $row is missing ($runs)"
  [ "$(dirname "$sent_dir")" = "$runs_p" ] || die "$sent must be a run directory for row $row ($runs/<timestamp>-<executor>)"
  [ -f "$sent_dir/brief.md" ] || die "$sent_dir/brief.md is missing. Use a run directory created by dispatch.sh."
  cp "$sent_dir/brief.md" "$runs/sent.md" || die "Could not write $runs/sent.md"
  if [ -n "$sent_sess" ]; then rs set "$row" session="$sent_sess" || exit 2; fi
  # Reserve Claude for the running agent until row-check.sh clears the marker.
  rs set "$row" agent_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)" || exit 2
  rs unset "$row" pending pending_sha >/dev/null 2>&1 || true
  echo "dispatch: Recorded send for row $row: $sent_dir${sent_sess:+, session $sent_sess}"
  exit 0
fi

[ -x "$hooks/pre-commit" ] && [ -x "$hooks/reference-transaction" ] || die "Required Git hooks are missing from $hooks"
case "$hooks" in *"'"*) die "A hook path with a single quote cannot go in GIT_CONFIG_PARAMETERS: $hooks" ;; esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/dispatch.XXXXXX") || die "Could not create a temporary directory"
claimed=0; apr=""; created_wt=""; created_branch=""
# On exit release the lock and clear this process's PID if still recorded. A --start worktree and branch
# created before state was recorded are cleaned up after rejection, error or interruption.
on_exit() {
  if [ -n "$created_wt" ]; then
    # The unused worktree is clean and its branch points at the target tip. Remove both without force.
    if git -C "$main_wt" worktree remove "$created_wt" >/dev/null 2>&1 && git -C "$main_wt" branch -d "$created_branch" >/dev/null 2>&1; then
      echo "dispatch: Removed unused worktree $created_wt and branch $created_branch from this dispatch" >&2
    else
      echo "dispatch: Could not remove worktree $created_wt and branch $created_branch. Inspect them before using git worktree remove and git branch -d." >&2
    fi
  fi
  lock_release
  if [ "$claimed" = 1 ] && [ "$(rs get "$row" pid 2>/dev/null || true)" = "$$" ]; then rs unset "$row" pid pid_start >/dev/null 2>&1 || true; fi
  rm -rf "$tmp"
}
trap on_exit EXIT
# Relay a signal to ap-run.sh, wait for its group to stop and exit with 128 plus the signal number.
on_signal() {
  local s=""
  trap '' TERM INT HUP
  if [ -n "$apr" ]; then
    kill -TERM "$apr" 2>/dev/null; wait "$apr" 2>/dev/null; rs unset "$row" pid pid_start >/dev/null 2>&1 || true
    # Record the interruption and any recovered executor session for a later --fix.
    rs set "$row" interrupted="signal $1 $(date -u +%Y-%m-%dT%H:%M:%SZ) run $out" >/dev/null 2>&1 || true
    s=$(read_session)
    if [ -n "$s" ]; then rs set "$row" session="$s" >/dev/null 2>&1 || true; fi
    echo "dispatch: Row $row interrupted. Continue with dispatch.sh $row --fix <instructions file>${s:+ (session $s)}" >&2
  fi
  echo "dispatch: Stopped on signal $1${apr:+ (cleaned up ap-run PID $apr)}" >&2
  exit "$2"
}
trap 'on_signal TERM 143' TERM; trap 'on_signal INT 130' INT; trap 'on_signal HUP 129' HUP
# Hold the dispatch lock for selection and reservation. Timeout after 60 seconds; aplock explains open failures.
take_lock() {
  local rc=0
  lock_take "$lock" 60 "dispatch.sh (row $row)" || rc=$?
  case "$rc" in 0) ;; 1) die "Could not acquire $lock within 60 seconds (owner $(lock_owner "$lock"))" ;; *) die "Could not acquire lock $lock. See the reason above." ;; esac
}
release_lock() { lock_release; }

check_can_start() {
  local why
  why=$("$here/ap-status.sh" --root "$main_wt" --can-start "$row") || die "$why: Use ap-status.sh --next to find runnable rows"
}

if [ -n "$start_dir" ]; then
  check_can_start
  case "$(rs get "$row" status 2>/dev/null || true)" in in-progress|"merge-pending"|"pr-pending") die "Row $row is already $(rs get "$row" status). Use --root with its recorded worktree." ;; esac
  pattern=$(cfg "branch") || exit 2
  want="${pattern//\{row\}/$row}"
  target=$(git -C "$main_wt" symbolic-ref --short -q HEAD) || die "Check out the target branch in the main worktree $main_wt"
  git -C "$main_wt" rev-parse -q --verify "refs/heads/$want" >/dev/null && die "Row branch $want already exists. Use its worktree as --root or clean up with abort-row.sh."
  [ ! -e "$start_dir" ] || die "$start_dir already exists. Choose a new directory."
  [ -z "$(git -C "$main_wt" status --porcelain --untracked-files=no)" ] || die "Main worktree $main_wt has local changes. Use a clean target checkout for the brief and preflight."
  # Resolve the brief, grade, preflight, concurrency and executor against the target before creating the worktree under lock.
  start_target="$target"; start_branch="$want"
  root=$(cd "$main_wt" && pwd -P)
  # Compose the future worktree path from the nearest existing ancestor's physical path. Step 8 verifies the result.
  start_wt="$start_dir"
  case "$start_wt" in /*) ;; *) start_wt="$PWD/$start_wt" ;; esac
  # Normalize trailing and repeated slashes and dot path segments the same way Git does.
  while :; do case "$start_wt" in */.) start_wt="${start_wt%/.}" ;; */) start_wt="${start_wt%/}" ;; *) break ;; esac; done
  slash=/
  while [[ "$start_wt" == *//* ]]; do start_wt=${start_wt//\/\//$slash}; done
  while [[ "$start_wt" == */./* ]]; do start_wt=${start_wt//\/.\//$slash}; done
  start_tail=""
  while [ ! -d "$start_wt" ]; do
    [ "${start_wt##*/}" != .. ] || die "The missing portion of --start path $start_dir contains '..'. Choose a path without parent components there."
    start_tail="/${start_wt##*/}$start_tail"; start_wt="${start_wt%/*}"; [ -n "$start_wt" ] || start_wt=/
  done
  start_base=$(cd "$start_wt" && pwd -P) || die "Cannot enter --start parent directory $start_wt"
  [ "$start_base" != / ] || start_base=""
  start_wt="$start_base$start_tail"
  start_dir="$start_wt"
  [ "$dry" -eq 0 ] || echo "== --start preview: create row branch $want from $target and worktree $start_dir"
fi

stale_sources() { # <brief>: print changed sources or return 1 for no markers. Compare brief.sh to the installed copy.
  local h p f cur n=0 saw_self=0 self
  self=$("$here/sha256.sh" "$here/brief.sh")
  while read -r h p; do
    n=$((n+1))
    case "$p" in /*) f="$p" ;; *) f="$main_wt/$p" ;; esac
    case "$f" in
      */brief.sh|brief.sh)
        saw_self=1
        [ "$h" = "$self" ] || echo "brief.sh"
        continue
        ;;
    esac
    if [ ! -f "$f" ]; then echo "$p (missing)"; continue; fi
    cur=$("$here/sha256.sh" "$f")
    [ "$cur" = "$h" ] || echo "$p"
  done < <(sed -n -E 's/^<!-- source: (.*) sha256:([0-9a-f]{64}) -->$/\2 \1/p' "$1")
  [ "$saw_self" -eq 1 ] || echo "brief.sh"
  [ "$n" -gt 0 ]
}
if [ -n "$brief_in" ]; then
  [ -f "$brief_in" ] || die "Brief $brief_in is missing"
  grep -qF "<!-- brief.sh row=$row " "$brief_in" || die "Brief $brief_in lacks the brief.sh header for row $row"
  changed=$(stale_sources "$brief_in") || die "Brief $brief_in has no source markers. Rebuild it with brief.sh $row."
  if [ -n "$changed" ]; then
    selfc="" otherc=""
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      case "$line" in
        brief.sh|*/brief.sh) selfc="${selfc}${line}
" ;;
        *) otherc="${otherc}${line}
" ;;
      esac
    done <<EOF
$changed
EOF
    if [ -n "$selfc" ]; then
      echo "dispatch: brief.sh changed. Regenerate the brief. Sources changed since $brief_in was built:" >&2
      printf '%s' "$selfc" | sed 's/^/- /' >&2
    fi
    if [ -n "$otherc" ]; then
      echo "dispatch: Brief sources changed. Regenerate the brief. Sources changed since $brief_in was built:" >&2
      printf '%s' "$otherc" | sed 's/^/- /' >&2
    fi
    echo "Run brief.sh $row again and reapply the row-specific instructions." >&2
    exit 2
  fi
  cp "$brief_in" "$tmp/brief.md"
else
  "$here/brief.sh" --root "$main_wt" "$row" > "$tmp/brief.md" || exit 2
fi

row_line=$(awk '/^## Rows \(/ { getline; print; exit }' "$tmp/brief.md")
row_grade=$(printf '%s\n' "$row_line" | awk -F ' — ' '{ for (i=2; i<=NF; i++) if (sub(/^grade: */, "", $i)) { sub(/ +$/, "", $i); print $i; exit } }')
case "$row_grade" in ""|high|mid|low) ;; *) die "Row $row grade must be high, mid or low" ;; esac
if [ -n "$row_grade" ]; then
  [ -z "$grade" ] || [ "$grade" = "$row_grade" ] || die "Row $row grade $row_grade conflicts with --grade $grade. Correct the grade in the plan row."
  grade="$row_grade"
fi
[ -n "$grade" ] || die "Row $row in the target plan ($main_wt) lacks grade: high|mid|low. Use high for structural, storage or cross-area design, mid for scoped content, client or docs work, and low for small mechanical edits. Use --grade only if the project has no plan format check."

alive() { [ -n "$1" ] && kill -0 "$1" 2>/dev/null && ps -o command= -p "$1" 2>/dev/null | grep -qE '(ap-run|dispatch)\.sh'; }
st() { rs get "$row" "$1" 2>/dev/null || true; }
read_state() { st_exec=$(st executor); st_sess=$(st session); st_pid=$(st pid); st_base=$(st base); st_wt=$(st worktree); }
read_state
mode=new; executor=""; session=""
if [ -n "$resume" ]; then
  [ -n "$st_exec" ] || die "No recorded executor for row $row. --resume requires its existing executor."
  mode=resume; executor="$st_exec"; session="$resume"
elif [ -n "$fix" ] && [ "$skips" = " " ] && [ -n "$st_exec" ] && [ -n "$st_sess" ]; then
  mode=resume; executor="$st_exec"; session="$st_sess"
fi
handover=0; [ "$mode" = new ] && [ -n "$fix" ] && handover=1
if [ "$mode" = new ] && [ -z "$start_dir" ]; then check_can_start; fi

# Run preflight in the worktree (main worktree before --start) outside the lock.
if [ "$dry" -eq 0 ]; then
  pre=$(cfg --optional "preflight") || exit 2
  if [ -n "$pre" ] && ! pout=$(cd "$root" && bash -c "$pre" 2>&1); then
    printf '%s\n' "$pout" | tail -20 >&2
    die "Preflight failed ($pre). Fix the issue above and retry."
  fi
fi

models() { "$here/models.sh" "$@"; }
models check >&2 || die "Invalid model or executor configuration. See above. Model table: $(models file)"
tsv_names() { models list --role "$grade"; }
claude_stale() {
  local t lim
  t=$(rs get "$1" agent_at 2>/dev/null || rs get "$1" started_at 2>/dev/null) || return 1
  lim=$(cfg "time limit" 2>/dev/null) || return 1
  jq -en --arg t "$t" --argjson lim "$lim" '(now - ($t | fromdateiso8601)) > $lim' >/dev/null 2>&1
}
busy_by() {
  local r e p
  for r in $(rs rows); do
    [ "$r" != "$row" ] || continue
    e=$(rs get "$r" executor 2>/dev/null) || continue
    [ "$e" = "$1" ] || continue
    p=$(rs get "$r" pid 2>/dev/null || true)
    if alive "$p"; then echo "$r"; return 0; fi
    # An in-progress Claude row is busy while a send is pending or before row-check clears agent_at.
    # A timeout releases the slot even if the agent marker survives an interruption.
    [ "$(rs get "$r" status 2>/dev/null || true)" = in-progress ] || continue
    if rs get "$r" pending >/dev/null 2>&1 || rs get "$r" agent_at >/dev/null 2>&1; then
      claude_stale "$r" || { echo "$r"; return 0; }
    fi
  done
  return 1
}
# Read quota and model listings outside the lock because lookup can be slow.
if [ "$mode" = new ]; then
  grade_tools=$(tsv_names)
  [ -n "$grade_tools" ] || die "No executor is enabled for grade $grade in $(models file)"
  if [ -n "$quota_json" ]; then q=$(cat "$quota_json") || die "Could not read quota file $quota_json"
  else q=$(python3 -I "$here/agent-quota.py" 2>/dev/null) || q="{}"; fi
  printf '%s' "$q" | jq -e 'type == "object"' >/dev/null 2>&1 || q="{}"
  qu=$(cfg --optional "quota unknown") || exit 2
  if [ "$qu" = hold ]; then
    q=$(printf '%s' "$q" | jq -c 'with_entries(if (.value | type) == "object" and .value.unmetered == true then .value += {eligible: false, reason: "quota unknown (quota unknown: hold)"} else . end)')
  fi
  [ "$dry" -eq 1 ] || models outdated >/dev/null
fi
# Hold the lock from here through reservation. Previews do not write and need no lock.
if [ "$dry" -eq 0 ]; then take_lock; read_state; fi
alive "$st_pid" && die "Row $row is already running (PID $st_pid, executor $st_exec)"
why=""; model_skips=""
# Defer a new assignment while "max parallel" other rows are active ("parallel" off means 1).
if [ "$mode" = new ]; then
  lim=$(cfg --optional "max parallel") || exit 2; label="max parallel $lim"
  if [ "$(cfg --optional "parallel")" = off ]; then lim=1; label="parallel off"; fi
  if [ -n "$lim" ]; then
    active=""
    for r in $(rs rows); do
      [ "$r" != "$row" ] || continue
      s=$(rs get "$r" status 2>/dev/null || true)
      case "$s" in in-progress|"merge-pending"|"pr-pending") active="${active}$label: row $r is $s"$'\n' ;; esac
    done
    if [ "$(printf '%s' "$active" | grep -c .)" -ge "$lim" ]; then
      if [ "$dry" -eq 1 ]; then why="$why$active"
      else printf '%s' "$active" | sed 's/^/dispatch: /'; echo "dispatch: Retry after a row finishes."; exit 31; fi
    fi
  fi
fi
# Refuse a new row once "max rows" rows were dispatched this run. Handovers continue an earlier assignment.
if [ "$mode" = new ] && [ "$handover" = 0 ]; then
  maxr=$(cfg --optional "max rows") || exit 2
  if [ -n "$maxr" ] && ! grep -qxF "$row" "$ledger" 2>/dev/null; then
    n=$(grep -c . "$ledger" 2>/dev/null || true); n=${n:-0}
    if [ "$n" -ge "$maxr" ]; then
      if [ "$dry" -eq 1 ]; then why="${why}max rows: $n of $maxr rows dispatched this run"$'\n'
      else echo "dispatch: max rows reached: $n of $maxr rows dispatched this run ($(tr '\n' ' ' < "$ledger")). Stop dispatching, let active rows finish and report. Row state is unchanged. dispatch.sh --new-run starts the next run."; exit 32; fi
    fi
  fi
fi
if [ "$mode" = new ]; then
  # Recheck deadlines at selection time using a snapshot of the cache.
  updates=$(models outdated --cached-only --json 2>/dev/null)
  case "$?" in 0|10) ;; *) updates='{"findings":[]}' ;; esac
  gone_models=$(jq -c --arg grade "$grade" '
    [.findings[] | select(.role == $grade)] as $rows
    | reduce ($rows[] | select(.status == "gone")) as $gone ({};
        ($gone.replacement // (first($rows[] | select(.tool == $gone.tool and .status == "newer") | .replacement) // "")) as $replacement
        | .[$gone.tool] = {model: $gone.model, replacement: $replacement})
  ' <<< "$updates")
  any_ok=0
  # Sort by remaining weekly percentage, then table order. Missing quotas sort last with -1.
  by_remaining=$(i=0; for n in $grade_tools; do
      printf '%s\t%s\t%s\n' "$(printf '%s' "$q" | jq -r --arg n "$n" '.[$n].weekly_remaining_pct // -1 | tostring')" "$i" "$n"; i=$((i+1))
    done | sort -t$'\t' -k1,1gr -k2,2n | cut -f3)
  for n in $by_remaining; do
    case "$skips" in *" $n "*) why="$why$n: --skip"$'\n'; continue ;; esac
    ok=$(printf '%s' "$q" | jq -r --arg n "$n" '.[$n].eligible // false')
    if [ "$ok" != true ]; then
      why="$why$n: quota ineligible($(printf '%s' "$q" | jq -r --arg n "$n" '.[$n].reason // .[$n].error // "lookup failed"'))"$'\n'; continue
    fi
    gone_model=$(jq -r --arg n "$n" '.[$n].model // empty' <<< "$gone_models")
    if [ -n "$gone_model" ] && [ "$(models get "$n" "$grade")" = "$gone_model" ]; then
      replacement=$(jq -r --arg n "$n" '.[$n].replacement' <<< "$gone_models")
      gone="$n: model $gone_model is gone${replacement:+ (suggested replacement: $replacement)}"
      why="$why$gone"$'\n'; model_skips="$model_skips$gone"$'\n'; continue
    fi
    any_ok=1
    if b=$(busy_by "$n"); then why="$why$n: busy with row $b"$'\n'; continue; fi
    executor="$n"; break
  done
  if [ -z "$executor" ]; then
    selection_rc=30
    if [ "$any_ok" -eq 1 ]; then selection_rc=31
    elif [ -n "$model_skips" ]; then selection_rc=2; fi
    if [ "$dry" -eq 0 ]; then
      printf '%s' "$why" | sed 's/^/- /'
      case "$selection_rc" in
        31) echo "dispatch: All eligible executors with available models are busy. Retry when one is free."; exit 31 ;;
        2) die "All quota-eligible executors have gone models. Review the model table." ;;
      esac
      echo "dispatch: No executor passed the quota gate. Wait until the next recheck:"
      if [ "$qu" = hold ]; then echo "dispatch: quota unknown is hold. Held executors have no recheck time. If none is listed below, stop dispatching and report."; fi
      printf '%s' "$q" | jq -r 'to_entries[] | select((.value | type) == "object" and .value.recheck_at != null) | "- \(.key).recheck_at \(.value.recheck_at) (\(.value.recheck_at | todate))"'
      exit 30
    fi
  fi
else
  tsv_names | grep -qxF "$executor" || die "Recorded executor $executor is not enabled for grade $grade in $(models file)"
  case "$skips" in *" $executor "*) die "--skip excludes recorded executor $executor" ;; esac
  if b=$(busy_by "$executor"); then
    echo "dispatch: Executor $executor is busy with row $b. Retry when it is free."; exit 31
  fi
  [ -n "$session" ] || die "No session ID to resume"
fi

# Read model and template cells with cut to preserve empty columns.
model=""; effort=""; t_start="-"; t_resume="-"; s_spec="-"; r_spec="-"
if [ -n "$executor" ]; then
  line=$(models def "$executor") || die "No executor table definition for $executor"
  col() { printf '%s\n' "$line" | cut -f"$1"; }
  t_start=$(col 2); t_resume=$(col 3); s_spec=$(col 4); r_spec=$(col 5)
  cell=$(models get "$executor" "$grade") || die "Executor $executor is missing from the model table"
  model="${cell%@*}"; case "$cell" in *@*) effort="${cell#*@}" ;; esac
fi

cautions_of() { awk '/^## Cautions/ { on = 1; next } /^## / { on = 0 } on && /^- / { print }' "$1"; }
prompt="$tmp/prompt.md"
# Agent tools lack a shell working directory, so include the row worktree in the prompt.
# For --start, use the expected path and verify it after creation.
if [ "$mode" = resume ]; then tpl_pre="$t_resume"; else tpl_pre="$t_start"; fi
prompt_wt="${start_wt:-$root}"
wt_section() {
  [ "$tpl_pre" = "-" ] || return 0
  printf '## Working directory (dispatch.sh)\nRow worktree: %s\nWork only in this directory. Run all commands here and read and edit only files beneath it using absolute paths. Do not modify other worktrees or the main repository.\n\n' "$prompt_wt"
  printf 'For tests, you may invoke this plugin helper from the worktree to allocate ALICE_PORT_BASE. Prefix each test command with python3 %q/with-ports.py (for example, python3 %q/with-ports.py make test).\n\n' "$here" "$here"
}
{
  if [ "$mode" = resume ]; then
    printf '# Resume row %s\n\n' "$row"
    wt_section
    printf 'Continue in the same session. Reread the entire brief below and follow it exactly. See "New cautions" and "Fix instructions" at the end for additions. Never commit, push or merge.\n\n'
  elif [ "$handover" = 1 ]; then
    printf '# Handoff for row %s\n\n' "$row"
    wt_section
    printf 'Take over from the previous executor. Inspect git status and git diff in this worktree. Build on the changes above the base commit without discarding or rewriting them from scratch. Apply the "Fix instructions" at the end. Read the entire brief below and follow it exactly. Never commit, push or merge.\n\n'
  else
    wt_section
  fi
  cat "$tmp/brief.md"
  if [ "$mode" = resume ] && [ -f "$runs/sent.md" ]; then
    cautions_of "$runs/sent.md" > "$tmp/old"
    cautions_of "$tmp/brief.md" | grep -vxF -f "$tmp/old" > "$tmp/new" || true
    printf '\n## New cautions (since last dispatch)\n'
    if [ -s "$tmp/new" ]; then cat "$tmp/new"; else echo "(none)"; fi
  fi
  if [ -n "$fix" ]; then
    printf '\n## Fix instructions (%s)\n' "$(basename "$fix")"
    cat "$fix"
  fi
} > "$prompt"
"$here/brief.sh" --root "$main_wt" --check "$prompt" || die "Prompt failed brief.sh --check. See the omissions above."

secs=$(cfg "time limit") || exit 2
# In agy's {allow_tests}, wrap executor test prefixes as ,"command(<prefix> *)".
# Wrap complete baseline commands as ,"command(<command>*)".
# The main agent alone runs full checks. Executors receive scoped tests and baseline tests.
# allow_rules <key> <suffix> renders allowlist fragments from the command list parsed by exec-tests.sh list.
# The parser rejects quotes and backslashes that cannot be embedded in a JSON rule string.
allow_rules() {
  local key="$1" tail="$2" cmds c out=""
  cmds=$("$here/exec-tests.sh" --root "$main_wt" list "$key") || exit 2
  while IFS= read -r c; do
    [ -z "$c" ] || out="$out,\"command($c$tail)\""
  done <<EOF
$cmds
EOF
  printf '%s' "$out"
}
allow_tests=$(allow_rules "executor tests" " *") || exit 2
allow_tests="$allow_tests$(allow_rules "baseline tests" "*")" || exit 2
# Add the row's acceptance command only to agy's allowlist.
allow_tests="$allow_tests$("$here/exec-tests.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} accept-allow "$row")"
if [ "$mode" = resume ]; then tpl="$t_resume"; else tpl="$t_start"; fi
argv=()
build_argv() { # <template> <output directory>
  local tpl="$1" o="$2" t
  argv=()
  while IFS= read -r t; do
    if [ "$t" = "{prompt}" ]; then argv+=("$(cat "$prompt")"); continue; fi
    t="${t//\{model\}/$model}"; t="${t//\{effort\}/$effort}"; t="${t//\{wt\}/$root}"
    t="${t//\{out\}/$o}"; t="${t//\{cache\}/$cache}"; t="${t//\{session\}/$session}"; t="${t//\{allow_tests\}/$allow_tests}"
    argv+=("$t")
  done <<EOF
$(printf '%s\n' "$tpl" | xargs -n1 printf '%s\n')
EOF
  [ "${#argv[@]}" -gt 0 ] || die "Command template for executor $executor is empty"
}
# Configure executor Git hooks and push restrictions. Recompute paths after --start creates the worktree.
blocked="autopilot-executor-no-push::"
cfg_entry() { case "$1$2" in *"'"*) die "A value with a single quote cannot go in GIT_CONFIG_PARAMETERS: $1=$2" ;; esac; printf " '%s=%s'" "$1" "$2"; }
make_env() {
  local r urls key u
  common=$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) && common=$(cd "$common" && pwd -P) || die "Could not read the Git common directory for $root"
  push_block=""
  for r in $(git -C "$root" remote); do
    urls=$(git -C "$root" config --get-all "remote.$r.pushurl" || true)
    if [ -n "$urls" ]; then key=insteadOf; else key=pushInsteadOf; urls=$(git -C "$root" config --get-all "remote.$r.url" || true); fi
    while IFS= read -r u; do [ -z "$u" ] || push_block="$push_block$(cfg_entry "url.$blocked.$key" "$u")"; done <<EOF
$urls
EOF
  done
  for u in "$root" "$common" ${main_wt:+"$main_wt"}; do push_block="$push_block$(cfg_entry "url.$blocked.pushInsteadOf" "$u")"; done
  hooks_env="${GIT_CONFIG_PARAMETERS:+$GIT_CONFIG_PARAMETERS }'core.hooksPath=$hooks'$push_block"
}
make_env

if [ "$dry" -eq 1 ]; then
  echo "== dispatch --dry-run (no launches or writes)"
  echo "Row: $row  Mode: $([ "$mode" = resume ] && echo "resume (session $session)" || echo "new assignment$([ "$handover" = 1 ] && echo " (handover)")")  grade: $grade"
  [ -z "$why" ] || { echo "Executors skipped during selection:"; printf '%s' "$why" | sed 's/^/- /'; }
  if [ -z "$executor" ]; then
    echo "Executor: none (a real dispatch would exit $selection_rc)"
  elif [ "$tpl" = "-" ]; then
    echo "Executor: $executor  Model: $model  (main agent sends via $([ "$mode" = resume ] && echo SendMessage || echo Agent) (a real dispatch would exit 20))"
  else
    build_argv "$tpl" "$runs/<timestamp>-$executor"
    printf 'Executor: %s  Model: %s%s  Time limit: %ss\n' "$executor" "$model" "${effort:+ ($effort)}" "$secs"
    printf 'Environment: GIT_CONFIG_PARAMETERS=%s AUTOPILOT_GIT_COMMON_DIR=%s AUTOPILOT_EXECUTOR=%s AUTOPILOT_ROW=%s\n' "$hooks_env" "$common" "$executor" "$row"
    printf 'Command (worktree %s):' "$root"
    for a in "${argv[@]}"; do case "$a" in *$'\n'*) printf ' <prompt, %s bytes>' "$(printf '%s' "$a" | wc -c | tr -d ' ')" ;; *) printf ' %q' "$a" ;; esac; done
    echo
  fi
  echo "== Prompt"
  cat "$prompt"
  exit 0
fi

[ -z "$model_skips" ] || { echo "Executors skipped during selection:"; printf '%s' "$model_skips" | sed 's/^/- /'; }

# 8. Create the worktree for --start, validate branch and base, record the reservation, release the lock and launch.
if [ -n "$start_dir" ]; then
  git -C "$main_wt" rev-parse -q --verify "refs/heads/$start_branch" >/dev/null && die "Row branch $start_branch was created during preflight"
  git -C "$main_wt" worktree add -q -b "$start_branch" "$start_dir" "$start_target" || die "Could not create worktree $start_dir"
  # on_exit cleans up this worktree if dispatch ends before recording the new attempt.
  created_wt=$(cd "$start_dir" && pwd -P); created_branch="$start_branch"
  [ "$created_wt" = "$prompt_wt" ] || die "Created worktree $created_wt differs from prompt path $prompt_wt"
  root="$created_wt"; st_base=""; st_wt=""
  make_env
  echo "dispatch: Started row $row from $start_target: branch $start_branch, worktree $root"
fi
# A new row never reuses the previous attempt's worktree.
[ -z "$st_wt" ] || [ "$st_wt" = "$root" ] || die "Use the recorded worktree $st_wt for row $row with --root"
if [ "$mode" = new ]; then
  pattern=$(cfg "branch") || exit 2
  want="${pattern//\{row\}/$row}"
  branch=$(git -C "$root" symbolic-ref --short -q HEAD || true)
  [ "$branch" = "$want" ] || die "Dispatch from row branch $want (currently '${branch:-detached HEAD}')"
  head=$(git -C "$root" rev-parse HEAD) || die "Could not read HEAD"
  base="${st_base:-$head}"
  [ "$head" = "$(git -C "$root" rev-parse "$base" 2>/dev/null)" ] || die "HEAD ($head) differs from recorded base ($base). Fold with changeset.sh or restore with abort-row.sh before retrying."
  if [ "$handover" = 0 ]; then
    [ -z "$(git -C "$root" status --porcelain)" ] || die "The worktree has local changes. A new assignment needs a clean base tree. Use abort-row.sh to restore or park it, or --fix <instructions file> to hand over the changes."
  fi
fi
mkdir -p "$runs" || die "Could not create $runs"
out="$runs/$(date -u +%Y%m%dT%H%M%SZ)-$executor"
mkdir -p "$out" || die "Could not create $out"
cp "$prompt" "$out/prompt.md"
cp "$tmp/brief.md" "$out/brief.md"
reworks=$(st rework_count)
reworks=${reworks:-0}
if [ -n "$fix" ]; then
  reworks=$((reworks + 1))
elif [ "$mode" = new ]; then
  reworks=0
fi
if [ "$mode" = new ]; then
  rs begin "$row" status=in-progress branch="$branch" worktree="$root" base="$base" executor="$executor" grade="$grade" model="$model" rework_count="$reworks" started_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)" || exit 2
  [ "$handover" = 1 ] || grep -qxF "$row" "$ledger" 2>/dev/null || printf '%s\n' "$row" >> "$ledger" || die "Could not record row $row in $ledger"
  created_wt=""; created_branch=""
else
  rs set "$row" grade="$grade" model="$model" rework_count="$reworks" || exit 2
fi

if [ "$tpl" = "-" ]; then
  rs set "$row" pending="$out" pending_sha="$(printf '%s' "$(cat "$out/prompt.md")" | "$here/sha256.sh")" || exit 2
  release_lock
  echo "Claude dispatch (model $model${effort:+, effort $effort}): prompt $out/prompt.md"
  if [ "$mode" = resume ]; then
    echo "Main agent: send this entire file via SendMessage(to: $session), then run dispatch.sh $row --sent $out."
  else
    echo "Main agent: send this entire file via Agent (model: $model${effort:+, effort: $effort}), then run dispatch.sh $row --sent $out --session <agent id>."
  fi
  exit 20
fi

case "$tpl" in *"{cache}"*) mkdir -p "$cache" && cache=$(cd "$cache" && pwd -P) || die "Could not create $cache" ;; esac
build_argv "$tpl" "$out"
# read_session extracts a session ID from the configured executor output, including partial output after interruption.
read_session() {
  case "$s_spec" in
    json:*) jq -r "${s_spec#json:} // empty" "$out/output" 2>/dev/null | head -1 ;;
    log:*) cat "$out/output" "$out/stderr" 2>/dev/null | awk -v p="${s_spec#log:}" '{ i = index($0, p); if (i) { s = substr($0, i + length(p)); sub(/^[ \t]+/, "", s); split(s, a, /[ \t]/); if (a[1] != "") { print a[1]; exit } } }' ;;
  esac
  return 0
}
marker=ALICE_DONE
# final_text prints the closing text: the response or result of the last JSON value, or the result file. Fall back to stdout.
final_text() {
  local t
  case "$r_spec" in
    file:*) t=$(cat "$out/${r_spec#file:}" 2>/dev/null); [ -z "${t//[[:space:]]/}" ] || { printf '%s\n' "$t"; return 0; } ;;
    *) jq -rs 'last | if (.result | type) == "object" then .result else . end | .response // .result // ""' "$out/output" 2>/dev/null && return 0 ;;
  esac
  cat "$out/output" 2>/dev/null
}
# finished <text> ignores blank lines and Markdown emphasis around the marker.
finished() { [ "$(printf '%s\n' "$1" | tr -d '\r\t `*' | sed '/^$/d' | tail -n 1)" = "$marker" ]; }
# refused_actions names what a stream-json run was denied: the refused tool calls after its last text, or its last refused call.
# If no call is marked as refused, use the tool call the turn ended on, then the action names. Print nothing without denied_actions.
refused_actions() {
  jq -rs '
    def name: .tool_info | .parameters.CommandLine // .parameters.Path // ((.error.message // empty) | split("\n")[0]);
    (last.result | objects | .denied_actions | select(length > 0)) as $denied
    | reduce .[].step_update as $s ({};
        if $s.step_type == "agent_response" and (($s.text_delta // "") | test("\\S")) then .now = [] | .end = []
        elif $s.step_type == "tool" then
          .end = [$s]
          | if ($s.tool_info.error.message // "") | contains("permission check failed") then .last = [$s] | .now += [$s] else . end
        else . end)
    | [([.now, .last, .end] | map(select(length > 0)) | .[0] // [])[] | name]
    | if length > 0 then . else [$denied[] | .action // .display_name // "unknown action"] end
    | join("; ")
  ' "$out/output" 2>/dev/null | "$here/redact.sh"
}
# set_pid records a PID and its start time for PID reuse checks in abort-row.sh.
set_pid() {
  local s
  s=$(LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//')
  if [ -n "$s" ]; then rs set "$row" pid="$1" pid_start="$s"; else rs set "$row" pid="$1" && rs unset "$row" pid_start; fi
}
# run_executor runs argv in $out, records the session, prints the result and sets rc.
# After exit 0 the row keeps this process's PID, so its executor stays occupied if a resume follows. on_exit clears it.
run_executor() {
  (
    cd "$root" || exit 2
    export GIT_CONFIG_PARAMETERS="$hooks_env" AUTOPILOT_GIT_COMMON_DIR="$common" AUTOPILOT_EXECUTOR="$executor" AUTOPILOT_ROW="$row"
    exec "$here/ap-run.sh" --out "$out" --split "$secs" -- python3 "$here/with-ports.py" "${argv[@]}"
  ) > "$out/ap-run.txt" 2>&1 &
  apr=$!
  set_pid "$apr" || echo "dispatch: Could not record the PID in row state" >&2
  cp "$tmp/brief.md" "$runs/sent.md"
  echo "dispatch: row $row → $executor ($model${effort:+ $effort}, $([ "$mode" = resume ] && echo "resume $session" || echo new assignment)), ap-run pid $apr, output $out"
  wait "$apr"; rc=$?
  apr=""
  if [ "$rc" -eq 0 ]; then set_pid "$$"; else rs unset "$row" pid pid_start; fi || true
  cat "$out/ap-run.txt"
  if [ "$rc" = 125 ] && grep -qs '^ERROR environment: with-ports:' "$out/stderr"; then
    die "ERROR environment: could not allocate executor ports ($out/stderr)"
  fi

  new_sess=$(read_session)
  if [ -n "$new_sess" ]; then
    rs set "$row" session="$new_sess" && echo "Session: $new_sess"
  else
    echo "dispatch: Could not read the session ID ($s_spec). Use --resume <session> to continue a known session." >&2
  fi
  echo "== Result"
  case "$r_spec" in
    json:*) jq "${r_spec#json:}" "$out/output" 2>/dev/null || echo "(Stdout is not JSON: $out/output)" ;;
    file:*) cat "$out/${r_spec#file:}" 2>/dev/null || echo "(Missing result file $out/${r_spec#file:})" ;;
  esac
}
set_pid "$$" || exit 2
claimed=1
rs unset "$row" interrupted >/dev/null 2>&1 || true
release_lock
run_executor
text=$(final_text); refused=$(refused_actions); said="$text"
if [ "$rc" -eq 0 ] && ! finished "$text" && [ -n "$refused" ] && [ -n "$new_sess" ] && [ "$t_resume" != "-" ]; then
  echo "dispatch: Executor $executor stopped at a refused action: $refused. Resuming session $new_sess once."
  mode=resume; session="$new_sess"; out="$out-resume"; prompt="$out/prompt.md"
  mkdir -p "$out" || die "Could not create $out"
  printf 'Your last turn ended when this action was refused: %s\nContinue row %s without it. The brief still applies.\n' "$refused" "$row" > "$prompt" || die "Could not write $prompt"
  build_argv "$t_resume" "$out"
  run_executor
  text=$(final_text); again=$(refused_actions); refused="${again:-$refused}"; said="$said"$'\n'"$text"
fi
# Accept a list marker, emphasis or backticks around the line, and backticks around the command.
not_run=$(printf '%s\n' "$said" | tr -d '\r' | sed -nE '
  s/^[[:space:]]*(([-*]|[0-9]+[.)])[[:space:]]+)?//; s/[[:space:]]+$//; s/^\*\*(ALICE_NOT_RUN:.*)\*\*$/\1/; s/^`(ALICE_NOT_RUN:.*)`$/\1/
  /^ALICE_NOT_RUN:/ { s/^ALICE_NOT_RUN:[[:space:]]*//; s/^`([^`]*)`$/\1/; /./p; }' | awk '!seen[$0]++')
if [ -n "$not_run" ]; then
  echo "dispatch: $executor could not run these commands. Review each one, then run it in $root unless the PR checks cover it:"
  printf '%s\n' "$not_run" | sed 's/^/- /'
fi
if [ "$rc" -ne 0 ]; then
  echo "dispatch: Executor $executor exited $rc ($(sed -n 2p "$out/exit" 2>/dev/null))${refused:+, permission denied (denied_actions: $refused)}. If its result is unusable, run abort-row.sh and use --skip $executor for the next executor."
  exit 1
fi
! finished "$text" || exit 0
if [ -n "${text//[[:space:]]/}" ]; then why="the final text does not end with $marker"; else
  why="the final text is empty"
  # Test logs and source text can contain these phrases, so they only qualify an empty result.
  denial=$(grep -ihF -m1 -e 'headless mode cannot prompt' -e 'no output produced' -e 'cannot prompt for permission' "$out/stderr" "$out/output" 2>/dev/null | head -1 | cut -c1-300)
  [ -n "$refused" ] || [ -z "$denial" ] || why="$why, permission denied ($denial)"
fi
echo "dispatch: Executor $executor exited 0 unfinished: $why${refused:+, permission denied (denied_actions: $refused)} (output $out)"
[ -z "$refused" ] || echo "dispatch: $executor denies permissions it cannot ask for. After user approval, add a narrow rule such as \"read_file(<path>)\" to --settings permissions.allow in the $executor row of ~/.config/alice/executors.tsv, excluding secret files."
echo "dispatch: Inspect the changes in $root. Continue usable work with dispatch.sh $row --fix <instructions file>. Otherwise run abort-row.sh $row and use --skip $executor for the next executor."
exit 1
}

main "$@"; exit
