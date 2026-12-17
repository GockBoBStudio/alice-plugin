#!/bin/bash
# review-check.sh [--root <dir>] [--state-dir <dir>] <row>
# Local adapter for review gates. Handle row state, the shared lock and a temporary worktree for the merge preview.
# Run review-gates.sh there and produce a draft in the review/verdict.md format for verdict.sh finalize.
# The row worktree, row branch and target branch stay intact. Remove the temporary worktree on exit.
# Sequence
#   1. Check row state and require a clean row worktree. Use the committed row branch tip.
#   2. Hold <state parent>/check.lock, shared with row-check.sh and merge-row.sh.
#   3. Create a detached worktree at the row tip. If the target is not its ancestor, merge --no-ff --no-commit <target>.
#      A conflict sets gates.merge=conflict. Otherwise preview_tree is the tree of the preview index.
#   4. Run optional env setup and env doctor, then check (or full check if needs full emits output against the target merge base).
#      Run command acceptance from ap-status.sh --accept-cmd. All commands run in the preview under ap-run.sh with "time limit".
#      Read settings and plans from the main worktree on the target side so row changes cannot override the checks.
#   5. changeset.sh uses the tip and target merge base for area, overlaps with other rows, T1 candidates and target-side intent diff.
#   6. Write <state parent>/verdicts/<row>/<timestamp>-<pid>.json and print its path last. Logs go in runs/<row>/<timestamp>-review-*/.
# Exit 0 when gates pass and no judgment is needed.
#      1 when merge, check or acceptance fails. Finalize as FAIL.
#      10 for a missing prerequisite (ESCALATE) or judgment items despite passing gates (T1, intent diff, out-of-area paths or overlap).
#      3 for a gate execution error (preparation, diagnosis, check launch or changeset). The draft error explains what happened. Finalize as ERROR.
#      2 for usage or state errors, including a missing row, worktree or branch, or a dirty row worktree. No draft is written.
main() {
set -u
shopt -u patsub_replacement 2>/dev/null || true
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "review-check: $*" >&2; exit 2; }
say() { echo "review-check: $*"; }
command -v jq >/dev/null || die "jq is required"

root="."; state_dir=""; row=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root requires a directory"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir requires a directory"; state_dir="$2"; shift 2 ;;
    -*) die "Unknown option $1" ;;
    *) [ -z "$row" ] || die "Specify one row"; row="$1"; shift ;;
  esac
done
[ -n "$row" ] || die "Usage: review-check.sh [--root <dir>] [--state-dir <dir>] <row>"
case "$row" in */*|.*|*[[:space:]]*|*[[:cntrl:]]*) die "Invalid row ID: '$row'" ;; esac

main_wt=$(git -C "$root" worktree list --porcelain 2>/dev/null | awk '/^worktree /{ print substr($0, 10); exit }')
[ -n "$main_wt" ] || die "Outside a Git repository. Specify --root <dir>."
main_wt=$(cd "$main_wt" && pwd -P) || die "Could not enter the main worktree"
rs() { "$here/rowstate.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} "$@"; }
cfg() { "$here/ap-config.sh" --root "$main_wt" "$@"; }
mg() { git -C "$main_wt" "$@"; }
[ -n "$state_dir" ] || state_dir=$(rs dir) || exit 2
state_dir=$(mkdir -p "$state_dir" && cd "$state_dir" && pwd -P) || die "Cannot use state directory $state_dir"

# 1. Row state and branch tip
rs exists "$row" || die "No state file for row $row ($state_dir)"
branch=$(rs get "$row" branch 2>/dev/null) || die "No recorded branch for row $row"
wt=$(rs get "$row" worktree 2>/dev/null) || die "No recorded worktree for row $row"
[ -d "$wt" ] || die "Worktree $wt for row $row is missing"
[ -z "$(git -C "$wt" status --porcelain)" ] || die "Row worktree $wt has local changes. Commit the checked tree before review."
tip=$(mg rev-parse -q --verify "refs/heads/$branch") || die "Row branch $branch is missing"
target=$(mg symbolic-ref --short -q HEAD) || die "Check out the target branch in the main worktree"
target_sha=$(mg rev-parse HEAD)
"$here/ap-status.sh" --root "$main_wt" --accept-kind "$row" >/dev/null || die "Row $row is not open in the target plan"
cfg "check" >/dev/null || exit 2

# 2. Lock and 3. Merge preview
. "$here/aplock.sh"
pv=""
cleanup() {
  if [ -n "$pv" ]; then
    mg worktree remove --force "$pv/t" >/dev/null 2>&1 || true
    rm -rf "$pv"; mg worktree prune >/dev/null 2>&1 || true
  fi
  lock_release
}
trap cleanup EXIT
trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP
lock_take "$(dirname "$state_dir")/check.lock" 0 "review-check.sh (row $row)" || die "Could not acquire the check and merge lock"
stamp=$(date -u +%Y%m%dT%H%M%SZ)
runs="$(dirname "$state_dir")/runs/$row"
vdir="$(dirname "$state_dir")/verdicts/$row"
mkdir -p "$vdir" || die "Could not create $vdir"
pv=$(mktemp -d "${TMPDIR:-/tmp}/ap-review.XXXXXX") || die "Could not create a temporary directory"
mg worktree add -q --detach "$pv/t" "$tip" >/dev/null 2>&1 || die "Could not create the preview worktree"
p="$pv/t"
merge=ff
if ! mg merge-base --is-ancestor "$target_sha" "$tip"; then
  if git -C "$p" merge -q --no-ff --no-commit "$target_sha" >/dev/null 2>&1; then merge=clean
  else merge=conflict; git -C "$p" merge --abort >/dev/null 2>&1 || true
  fi
fi

# 4–6. Run shared gates in the preview using target-side settings from the main worktree.
rc=0
"$here/review-gates.sh" --dir "$p" --config-root "$main_wt" --head "$tip" --base "$target_sha" --target "$target" \
  --merge "$merge" --row "$row" --state-dir "$state_dir" --runs "$runs" --out "$vdir/$stamp-$$.json" || rc=$?
exit "$rc"
}

main "$@"; exit
