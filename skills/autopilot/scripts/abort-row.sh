#!/bin/bash
# Stop execution and clean up the row worktree (F2), before reassignment or placing the row on hold.
#   abort-row.sh [--root <dir>] [--state-dir <dir>] [--wait <seconds>] <row> [--keep | --discard-commits | --park]
#     --root       Row worktree, defaulting to the current directory. The repository root must match the recorded worktree,
#                  on the recorded row branch, and must differ from the main worktree.
#                  Reject a different branch or detached HEAD.
#     --state-dir  Row state directory (default rowstate.sh dir). Logs are alongside it in runs/<row>/.
#     --wait       Seconds to wait for the recorded PID before TERM (default 5).
#   Choose at most one mode.
#     Default      Restore the base commit only if it is still the branch tip.
#                  Choose a mode below when the branch contains additional commits.
#     --keep       Save the worktree, including untracked files, under refs/autopilot/wip/<row>/<timestamp> and restore base.
#                  Use a temporary index and commit-tree with HEAD as parent so additional commits remain reachable.
#     --discard-commits  Restore base without a WIP ref. Additional commits remain only in the reflog.
#     --park       Keep branch commits, save uncommitted and untracked changes under a WIP ref, then restore HEAD.
#                  Use this for a hold-decision or hold-blocked row.
#   Restore with git diff --binary <ref>^ <ref> | git apply, including deletions, or git checkout <ref> -- <path>.
# Validate the worktree, branch and base before stopping any processes.
#   1. Wait for the recorded row PID if its start time matches pid_start (where recorded).
#      Its command must be ap-run.sh with the row run path or dispatch.sh with the row ID.
#      Send TERM if it remains alive. Wait for row dispatch.sh to finish writing PID and session state,
#      even if the recorded PID already exited. Find surviving descendants in procs.start and procs.end under runs/<row>/,
#      excluding *-merge-* runs. Check their start times before TERM and KILL. Clear pid, pid_start and session
#      so another executor does not resume with stale assumptions after the worktree is restored.
#   2. Save changes for --keep or --park. 3. Restore base (HEAD for --park) and clean untracked files.
# Ignored files, such as local environment configuration and build output, stay in the worktree.
# WIP records the worktree contents, without a separate copy of the staging index.
# A file staged at one version and then edited is saved in its final worktree version.
# Claude subagents have no recorded PID. The main agent stops them first.
# Exit 0 after stop and cleanup, or 2 for invalid location, state, mode, arguments or a process that did not stop.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "abort-row: $*" >&2; exit 2; }
say() { echo "abort-row: $*"; }

root="."; state_dir=""; row=""; mode=""; wait_s=5
set_mode() { [ -z "$mode" ] || die "Choose at most one of --keep, --discard-commits and --park"; mode="$1"; }
while [ $# -gt 0 ]; do
  case "$1" in
    --root|--state-dir|--wait)
      [ $# -ge 2 ] || die "$1 requires a value"
      case "$1" in --root) root="$2" ;; --state-dir) state_dir="$2" ;; --wait) wait_s="$2" ;; esac
      shift 2 ;;
    --keep) set_mode keep; shift ;;
    --discard-commits) set_mode discard; shift ;;
    --park) set_mode park; shift ;;
    -*) die "Unknown option $1" ;;
    *) [ -z "$row" ] || die "Specify one row"; row="$1"; shift ;;
  esac
done
[ -n "$row" ] || die "Usage: abort-row.sh [--root <dir>] [--state-dir <dir>] [--wait <seconds>] <row> [--keep | --discard-commits | --park]"
case "$row" in */*|.*) die "Invalid row ID: '$row'" ;; esac
case "$wait_s" in ""|*[!0-9]*) die "--wait requires an integer in seconds" ;; esac

canon() { (cd "$1" 2>/dev/null && pwd -P); }
top=$(git -C "$root" rev-parse --show-toplevel 2>/dev/null) || die "Outside a Git repository. Run from the row worktree."
top=$(canon "$top") || die "Could not enter $top"
main_wt=$(git -C "$top" worktree list --porcelain | awk '/^worktree /{ print substr($0, 10); exit }')
main_wt=$(canon "$main_wt") || die "Could not enter the main worktree"
rs() { "$here/rowstate.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} "$@"; }
st() { rs get "$row" "$1" 2>/dev/null || true; }
[ -n "$state_dir" ] || state_dir=$(rs dir) || exit 2

# Work only in the recorded row worktree, on its branch and outside the main worktree.
[ "$top" != "$main_wt" ] || die "Use --root with the row worktree. The main worktree ($top) cannot be restored here."
rs exists "$row" || die "No state file for row $row ($state_dir)"
wt=$(st worktree); base=$(st base); branch=$(st branch)
[ -n "$wt" ] || die "No recorded worktree for row $row"
[ -n "$base" ] || die "No recorded base commit for row $row"
[ -n "$branch" ] || die "No recorded branch for row $row"
wt_c=$(canon "$wt") || die "Recorded worktree $wt is missing"
[ "$top" = "$wt_c" ] || die "Worktree $top differs from the recorded worktree $wt_c for row $row"
cur=$(git -C "$top" symbolic-ref --short -q HEAD) || die "HEAD is detached in $top. Check out row branch $branch before retrying."
[ "$cur" = "$branch" ] || die "Worktree $top is on $cur. Check out row branch $branch before retrying."
base_c=$(git -C "$top" rev-parse -q --verify "$base^{commit}") || die "Base commit $base was not found"

# Check for additional commits before and after stopping processes. Default mode requires HEAD to match base.
commits_guard() {
  local h
  [ -z "$mode" ] || return 0
  h=$(git -C "$top" rev-parse HEAD) || die "Could not read HEAD"
  [ "$h" != "$base_c" ] || return 0
  die "Branch $branch tip (${h:0:12}) differs from base ${base_c:0:12}. Commits after base: $(git -C "$top" rev-list --count "$base_c..$h"). Choose --keep to save WIP and restore base, --discard-commits to restore base without WIP, or --park to keep the branch and save uncommitted changes."
}
commits_guard

# 1. Stop row processes.
alive() { kill -0 "$1" 2>/dev/null; }
lstart() { LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//'; }
runs_dir="$(dirname "$state_dir")/runs/$row"
runs_c=$(canon "$runs_dir") || runs_c=""
# has_row_arg <command line> checks for the row ID as a whole argument.
has_row_arg() { case " $1 " in *" $row "*) return 0 ;; esac; return 1; }
# row_proc <pid> checks that a recorded PID still belongs to this row's dispatch.sh or ap-run.sh.
row_proc() {
  local cmd want
  cmd=$(ps -o command= -p "$1" 2>/dev/null) || return 1
  want=$(st pid_start)
  if [ -n "$want" ] && [ "$(lstart "$1")" != "$want" ]; then return 1; fi
  case "$cmd" in
    *ap-run.sh*)
      case "$cmd" in *"$runs_dir/"*) return 0 ;; esac
      if [ -n "$runs_c" ]; then case "$cmd" in *"$runs_c/"*) return 0 ;; esac; fi
      return 1 ;;
    *dispatch.sh*) has_row_arg "$cmd" ;;
    *) return 1 ;;
  esac
}
# row_dispatchers finds dispatch.sh PIDs with this row ID as an argument.
row_dispatchers() {
  LC_ALL=C ps -axo pid=,command= 2>/dev/null | while read -r p c; do
    case "$c" in *dispatch.sh*) if has_row_arg "$c" && [ "$p" != "$$" ]; then echo "$p"; fi ;; esac
  done
}
pid=$(st pid)
if [ -n "$pid" ] && alive "$pid"; then
  if row_proc "$pid"; then
    n=0; while alive "$pid" && [ "$n" -lt "$wait_s" ]; do sleep 1; n=$((n+1)); done
    if alive "$pid"; then
      say "① PID $pid is still running. Sending TERM."
      kill -TERM "$pid" 2>/dev/null
      # ap-run signals descendants and escalates after five seconds. dispatch.sh exits after ap-run stops.
      n=0; while alive "$pid" && [ "$n" -lt 15 ]; do sleep 1; n=$((n+1)); done
      alive "$pid" && die "PID $pid is still running 15 seconds after TERM. Inspect it before retrying."
    fi
    say "① PID $pid exited"
  else
    say "① Recorded PID $pid no longer identifies this row's dispatch.sh or ap-run.sh. Skipping it."
  fi
fi
# Wait for dispatch.sh to finish writing PID and session state before clearing those fields.
n=0; while [ -n "$(row_dispatchers)" ] && [ "$n" -lt 15 ]; do sleep 1; n=$((n+1)); done
left=$(row_dispatchers | tr '\n' ' ')
[ -z "$left" ] || die "Row $row dispatch.sh (PID $left) did not exit within 15 seconds. Inspect it before retrying."
# Match descendants by start time. A *-merge-* run belongs to merge-row.sh and is outside this row execution.
left=""; still=""
for f in "$runs_dir"/*/procs.start "$runs_dir"/*/procs.end; do
  [ -f "$f" ] || continue
  case "$(basename "$(dirname "$f")")" in *-merge-*) continue ;; esac
  while read -r p _pp _pg l1 l2 l3 l4 l5 _rest; do
    case "$p" in ""|*[!0-9]*) continue ;; esac
    [ "$(lstart "$p")" = "$l1 $l2 $l3 $l4 $l5" ] || continue
    case " $left " in *" $p "*) ;; *) left="$left $p" ;; esac
  done < "$f"
done
if [ -n "$left" ]; then
  say "① Sending TERM to surviving descendants:$left"
  # shellcheck disable=SC2086
  kill -TERM $left 2>/dev/null
  n=0; while [ "$n" -lt 5 ]; do still=""; for p in $left; do alive "$p" && still="$still $p"; done; [ -n "$still" ] || break; sleep 1; n=$((n+1)); done
  # shellcheck disable=SC2086
  [ -z "$still" ] || { kill -KILL $still 2>/dev/null; sleep 1; }
  for p in $left; do alive "$p" && [ -n "$(lstart "$p")" ] && die "Descendant $p did not stop. Inspect it before retrying."; done
fi
commits_guard
rs unset "$row" pid pid_start session agent_at interrupted || exit 2

# 2. Save WIP. Both modes parent the saved tree at HEAD. --keep also preserves reachability of commits after base.
head=$(git -C "$top" rev-parse HEAD) || die "Could not read HEAD"
if [ "$mode" = keep ] || [ "$mode" = park ]; then
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/abort-row.XXXXXX") || die "Could not create a temporary directory"
  trap 'rm -rf "$tmp"' EXIT
  export GIT_INDEX_FILE="$tmp/index"
  git -C "$top" read-tree HEAD && git -C "$top" add -A -- . && tree=$(git -C "$top" write-tree) || die "Could not stage the worktree in a temporary index"
  unset GIT_INDEX_FILE
  if [ "$tree" = "$(git -C "$top" rev-parse "HEAD^{tree}")" ] && { [ "$mode" = park ] || [ "$head" = "$base_c" ]; }; then
    say "② No changes to save. The worktree matches the $([ "$mode" = park ] && echo "branch tip" || echo "base commit")."
  else
    when=$(date -u +%Y%m%dT%H%M%SZ)
    ref="refs/autopilot/wip/$row/$when"
    c=$(git -C "$top" commit-tree "$tree" -p "$head" -m "autopilot wip $row $when ($mode, base $base_c)") || die "Could not create the WIP commit object"
    git -C "$top" update-ref "$ref" "$c" "" || die "Could not create $ref. If a ref with this timestamp already exists, retry."
    say "② Saved WIP: $ref ($c). Restore with git diff --binary $ref^ $ref | git apply or git checkout $ref -- <path>"
  fi
elif [ -n "$(git -C "$top" status --porcelain)" ] || [ "$head" != "$base_c" ]; then
  say "② Discarding without saving: $(git -C "$top" status --porcelain | wc -l | tr -d ' ') paths and $(git -C "$top" rev-list --count "$base_c..HEAD") commits after base$([ "$mode" = discard ] && echo " (--discard-commits)")"
fi

# 3. Restore the worktree.
if [ "$mode" = park ]; then
  git -C "$top" reset -q --hard HEAD && git -C "$top" clean -fdq || die "Reset or clean failed"
  say "③ Parked $top and cleared uncommitted changes. Branch $branch remains at ${head:0:12}."
else
  git -C "$top" reset -q --hard "$base_c" && git -C "$top" clean -fdq || die "Reset or clean failed"
  say "③ Restored $top to base commit ${base_c:0:12}. Use dispatch.sh $row for the next executor."
fi
exit 0
}

main "$@"; exit
