#!/bin/bash
# row-check.sh [--root <dir>] [--state-dir <dir>] [--full] [--allow-empty] <row>
# Run the configured check or full check under ap-run.sh in the recorded row worktree.
# Hold check.lock, shared with merge-row.sh, until the checks and preparation finish.
# Read commands and limits from the main worktree on the target side.
# Before checking, confirm something changed relative to the recorded base. For docs-only selection and needs full,
# use the row's diff after target integration (staged MERGE_HEAD or the relevant merge base).
# For a staged target merge, also evaluate needs full against HEAD to cover the target changes entering the merge commit.
# If there are no commits or working changes, including untracked files, count a failure without running checks.
# --allow-empty is for rows that legitimately do work outside the repository.
# Clear agent_at to release the Claude executor once its work is done.
# Reset check_fails on success and increment on failure, including timeout 142. If ap-run never writes an exit file,
# exit 2 without counting a failure. Logs go to runs/<row>/<timestamp>-check-<pid>/ beside the state directory.
# Once changes are confirmed, run setup, diagnosis and checks under the lock.
# For eligible docs-only rows, use docs check instead of setup, diagnosis and needs full. Conditions include no --full and no stamp check.
# Run plan-lint.sh first if plans changed; skip the check entirely if no docs command remains.
# In PR mode ("review env" github-pr), skip setup, diagnosis and checks and say the PR runs them. Run plan-lint.sh when plans changed.
# Keep the checks while a target merge is staged, since commit hooks need the checked tree.
# Exit 0 on success.
#      1 on check failure that can be retried after rework.
#      3 for environment setup or diagnosis errors. Do not increment check_fails.
#      10 for a project prerequisite marker, "alice: missing prerequisite: <reason>". Do not increment check_fails.
#      12 when the same issue fails twice or consecutive failures reach the cap (default 5).
#         Park the row with abort-row.sh <row> --park and proceed to an independent row.
#      2 for usage, configuration, state or launch errors. Do not increment check_fails.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { reason="$*"; echo "row-check: $*" >&2; exit 2; }
. "$here/aplock.sh"

root=""; state_dir=""; full=0; row=""; allow_empty=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root requires a directory"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir requires a directory"; state_dir="$2"; shift 2 ;;
    --full) full=1; shift ;;
    --allow-empty) allow_empty=1; shift ;;
    -*) die "Unknown option $1" ;;
    *) [ -z "$row" ] || die "Specify one row"; row="$1"; shift ;;
  esac
done
[ -n "$row" ] || die "Usage: row-check.sh [--root <dir>] [--state-dir <dir>] [--full] [--allow-empty] <row>"
[ -n "$root" ] || root=.
rs() { "$here/rowstate.sh" --root "$root" ${state_dir:+--state-dir "$state_dir"} "$@"; }
trap lock_release EXIT
state_dir=$(rs dir) || exit 2
rs exists "$row" || die "No state file for row $row ($state_dir). Run dispatch.sh first."
wt=$(rs get "$row" worktree 2>/dev/null) || die "No recorded worktree for row $row"
[ -d "$wt" ] || die "Worktree $wt for row $row is missing"
branch=$(rs get "$row" branch 2>/dev/null || true)
[ -z "$branch" ] || [ "$(git -C "$wt" symbolic-ref --short -q HEAD)" = "$branch" ] || die "Worktree $wt is not on row branch $branch"
key="check"; [ "$full" -eq 0 ] || key="full check"
# Read configuration from the main worktree so row changes cannot override its checks.
main_wt=$(git -C "$wt" worktree list --porcelain | awk '/^worktree /{ print substr($0, 10); exit }')
if [ "$full" -eq 1 ]; then
  # Explicit --full falls back to check for projects without a separate full check command.
  cmd=$("$here/ap-config.sh" --root "$main_wt" --optional "full check") || exit 2
  if [ -z "$cmd" ]; then
    key="check"; echo "row-check: Using \"check\" for --full because \"full check\" is unset"
    cmd=$("$here/ap-config.sh" --root "$main_wt" "check") || exit 2
  fi
else
  cmd=$("$here/ap-config.sh" --root "$main_wt" "$key") || exit 2
fi
secs=$("$here/ap-config.sh" --root "$main_wt" "time limit") || exit 2
rs unset "$row" agent_at >/dev/null 2>&1 || true
# Count a missing changeset as a failure.
fail_count() { # <reason> [<output file>]: increment consecutive failures and exit 1 or 12.
  # Stop when failure signatures overlap or the consecutive count reaches the cap.
  # With no output, use the reason itself as the signature item.
  local n items sigf j jrc shared
  reason="$1"
  [ "$reason" != "변경 없음" ] || reason="No changes"
  n=$(rs get "$row" check_fails 2>/dev/null || echo 0)
  n=$((n + 1))
  rs set "$row" check_fails="$n" || exit 2
  sigf="$(dirname "$state_dir")/runs/$row/check.sig"; mkdir -p "$(dirname "$sigf")"
  items=$(mktemp "${TMPDIR:-/tmp}/row-check-sig.XXXXXX") || exit 2
  if [ -n "${2:-}" ] && [ -f "$2" ]; then "$here/fail-sig.sh" check "$2" > "$items" 2>/dev/null || : > "$items"
  else printf '<%s>\n' "$1" > "$items"; fi
  j=$("$here/fail-sig.sh" judge "$sigf" "$items" "$n"); jrc=$?
  rm -f "$items"
  shared="${j#same }"
  [ "$shared" != "<변경 없음>" ] || shared="<No changes>"
  case "$jrc:$j" in
    12:same*) echo "row-check: Circuit breaker: row $row failed again for the same issue ($n consecutive, shared item: $shared, $reason). Record hold-blocked with the reason and run abort-row.sh $row --park before proceeding to an independent row." >&2; exit 12 ;;
    12:*) echo "row-check: Circuit breaker: row $row reached the cap of $n consecutive failures ($reason). Record hold-blocked and run abort-row.sh $row --park before proceeding to an independent row." >&2; exit 12 ;;
    0:*) ;;
    *) [ "$n" -lt 2 ] || { echo "row-check: Circuit breaker: row $row has $n consecutive failures and signature comparison failed ($reason). Run abort-row.sh $row --park." >&2; exit 12; } ;;
  esac
  if [ "$n" -ge 2 ]; then
    echo "row-check: Row $row check failed ($reason, $n consecutive, different from the previous failure). Send fix instructions with dispatch.sh $row --fix and retry." >&2
  else
    echo "row-check: Row $row check failed ($reason, $n consecutive). Send fix instructions with dispatch.sh $row --fix and retry." >&2
  fi
  exit 1
}
if [ "$allow_empty" -eq 0 ]; then
  rbase=$(rs get "$row" base 2>/dev/null || true)
  if [ -n "$rbase" ] && [ "$(git -C "$wt" rev-parse HEAD)" = "$(git -C "$wt" rev-parse "$rbase^{commit}" 2>/dev/null)" ] &&
     [ -z "$(git -C "$wt" status --porcelain)" ]; then
    echo "row-check: Row $row has no changes after base ${rbase:0:12}, either committed or uncommitted. Check the dispatch output and reassign, using --skip <executor> after a permission denial. Use --allow-empty for work outside the repository." >&2
    fail_count "변경 없음"
  fi
fi

. "$here/gate-lib.bash"
# diff_base uses MERGE_HEAD when a target merge is staged. Otherwise choose the newest applicable merge base
# of HEAD with the target or origin/target, provided it descends from the recorded row base.
# This excludes other rows merged into the target from this row's change classification.
diff_base() {
  local b t c mh r
  if mh=$(git -C "$wt" rev-parse -q --verify MERGE_HEAD); then printf '%s\n' "$mh"; return 0; fi
  b=$(rs get "$row" base 2>/dev/null) || return 1
  [ -n "$b" ] || return 1
  t=$(git -C "$main_wt" symbolic-ref --short -q HEAD) || { printf '%s\n' "$b"; return 0; }
  for r in "refs/heads/$t" "refs/remotes/origin/$t"; do
    c=$(git -C "$wt" merge-base HEAD "$r" 2>/dev/null) || continue
    git -C "$wt" merge-base --is-ancestor "$b" "$c" 2>/dev/null && b="$c"
  done
  printf '%s\n' "$b"
}
# Use docs check for eligible docs-only changes. A changed plan also triggers plan-lint.sh. --full bypasses this selection.
pick=check
if [ "$full" -eq 0 ]; then
  pbase=$(diff_base || true)
  if [ -n "$pbase" ]; then
    pfiles=$({ git -C "$wt" -c core.quotepath=off diff --no-renames --name-only "$pbase"; git -C "$wt" -c core.quotepath=off ls-files --others --exclude-standard; } | sort -u)
    gate_pick "$main_wt" "$pfiles" || exit 2
  fi
fi

if [ "$("$here/ap-config.sh" --root "$main_wt" --optional "review env")" = github-pr ] && ! git -C "$wt" rev-parse -q --verify MERGE_HEAD >/dev/null; then
  lbase=$(diff_base || true)
  if [ -n "$lbase" ] && { git -C "$wt" -c core.quotepath=off diff --no-renames --name-only "$lbase"; git -C "$wt" -c core.quotepath=off ls-files --others --exclude-standard; } |
     "$here/change-kind.sh" --root "$main_wt" | cut -f1 | grep -qx plan; then
    lint=$(mktemp "${TMPDIR:-/tmp}/row-check-lint.XXXXXX") || exit 2
    "$here/plan-lint.sh" --root "$main_wt" --dir "$wt" > "$lint" 2>&1 || { cat "$lint" >&2; fail_count "plan-lint" "$lint"; }
    rm -f "$lint"
  fi
  rs set "$row" check_fails=0 || exit 2
  echo "row-check: PR mode: skipped setup, diagnosis and check for row $row. The PR runs them."
  exit 0
fi
lock_take "$(dirname "$state_dir")/check.lock" 0 "row-check.sh (row $row)" || die "Could not acquire the check and merge lock"
out="$(dirname "$state_dir")/runs/$row/$(date -u +%Y%m%dT%H%M%SZ)-check-$$"
if [ "$pick" = skip ]; then
  rs set "$row" check_fails=0 || exit 2
  echo "row-check: Skipping checks for docs-only row $row (docs check: skip)"
  exit 0
fi
[ "$pick" = check ] || { cmd="$pick_cmd"; echo "row-check: Running the docs check for docs-only row $row ($cmd)"; }
error=""
[ "$pick" != check ] || gate_environment "$main_wt" "$wt" "$out" || exit 2
if [ -n "$error" ]; then
  printf 'row-check: %s\n' "$error" >&2; exit 3
fi
# Check needs full before execution when --full was not requested, to select the right verification stamp.
if [ "$full" -eq 0 ] && [ "$pick" = check ]; then
  need_cmd=$("$here/ap-config.sh" --root "$main_wt" "needs full" 2>/dev/null) || need_cmd=""
  if [ -n "$need_cmd" ]; then
    base=$(diff_base || true)
    [ -n "$base" ] || die "Cannot evaluate needs full without a recorded base for row $row"
    # For a staged merge, evaluate the change both relative to the target (MERGE_HEAD) and relative to HEAD.
    # The commit hook compares against HEAD and can require full checks for target-side integration changes.
    bases="$base"
    if git -C "$wt" rev-parse -q --verify MERGE_HEAD >/dev/null; then bases="$base $(git -C "$wt" rev-parse HEAD)"; fi
    need_err=$(mktemp); need_out=""; need_rc=0
    for b in $bases; do
      o=$(cd "$wt" && bash -c "${need_cmd//<base>/$b}" 2>>"$need_err") || { need_rc=$?; break; }
      need_out=$(printf '%s\n%s\n' "$need_out" "$o" | sed '/^$/d' | sort -u)
    done
    if [ "$need_rc" -ne 0 ]; then
      echo "row-check: needs full failed (exit $need_rc). Running the full check." >&2
      sed 's/^/    /' "$need_err" >&2
      key="full check"
    elif [ -n "$need_out" ]; then
      echo "row-check: Changed paths require integration testing. Running the full check."
      printf '%s\n' "$need_out" | sed 's/^/    /'
      key="full check"
    fi
    rm -f "$need_err"
    if [ "$key" != "check" ]; then
      # Integration work must have a full check command.
      cmd=$("$here/ap-config.sh" --root "$main_wt" --optional "$key") || exit 2
      [ -n "$cmd" ] || die "The \"needs full\" setting requires integration tests, but \"full check\" is unset. Configure it in CLAUDE.md. Use the check command if it already includes integration tests."
    fi
  fi
fi

t0=$(date +%s)
(cd "$wt" && exec "$here/ap-run.sh" --out "$out" "$secs" -- python3 "$here/with-ports.py" bash -c "$cmd")
rc=$?
took=$(( $(date +%s) - t0 ))
[ -f "$out/exit" ] || die "Could not launch the check (ap-run exit $rc). Fix the configuration and retry. The failure count is unchanged."
gate_port_error "$rc" "$out" && die "ERROR environment: could not allocate check ports ($out/output)"
marker=$(gate_marker "$out/output")
if [ -n "$marker" ]; then
  printf 'row-check: ESCALATE\n%s\n' "$marker" >&2
  exit 10
fi
if [ "$rc" -eq 0 ]; then
  rs set "$row" check_fails=0 || exit 2
  echo "row-check: Row $row check passed ($cmd) in ${took}s"
  # Track duration and slowdown warnings for ordinary checks, excluding docs-only gates.
  if [ "$pick" = check ]; then
    target=$("$here/ap-config.sh" --root "$main_wt" --optional "check target" 2>/dev/null) || target=""
    "$here/check-time.sh" record "$(dirname "$state_dir")/check-times.tsv" "$key" "$took" "$row" ${target:+--target "$target"} |
      sed 's/^/row-check: /' || true
  fi
  exit 0
fi
if [ "$rc" -eq 142 ]; then fail_count "time limit"; fi
fail_count "exit $rc, output $out" "$out/output"
}

main "$@"; exit
