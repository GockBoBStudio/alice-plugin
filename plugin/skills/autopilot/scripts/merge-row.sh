#!/bin/bash
# merge-row.sh: Merge a merge-pending row into the target branch and clean up.
#   merge-row.sh [--root <dir>] [--state-dir <dir>] [--t1-approved] <row>
# --root accepts any directory in the repository. It defaults to the current directory.
# The first worktree supplies the target branch and the autopilot settings in CLAUDE.md.
# --state-dir overrides rowstate.sh's default. Checks use runs/<row>/<timestamp>-merge-check/ beside it.
# --t1-approved requires the user's approval under the row in the target plan.
#
# The check.lock shared with row-check.sh serializes checks and merges.
# ① Verify row state, branch, recorded head, and worktree cleanliness. A completed merge
#    resumes at ⑤ if its Row trailer and parents identify it. A row still at its base gets
#    an empty commit after review. Other already-integrated tips are refused.
#    Required review is the highest configured level among changed file kinds. The default
#    is code=2, test=1, docs=0. Renames count both paths and plan files count as docs.
#    A nonzero level requires a finalized PASS linked to the exact reviewed tree. For
#    an integration commit, compare its first parent's tree. An empty row uses the highest level.
#    Recover interrupted target integrations and target merges only when their MERGE_HEAD
#    identifies this row's operation. Keep unrelated changes for the cleanliness check.
#    Run the optional intent diff from the target before running checks on the row branch.
#    Changes to intent checks or verification infrastructure require committed user approval.
# ② If needed, integrate the target in the row worktree with --no-ff --no-commit.
#    Reuse check and acceptance results if the tree matches the review preview. An existing
#    stamp can also cover the tree. Otherwise run configured setup and diagnosis, check,
#    and full check if required by the stamp check. Docs-only changes use the docs check,
#    with plan-lint.sh first for plan changes. Rerun command acceptance if the preview differs.
#    Use the configured time limit. Conflicts, failures, or signals abort integration and
#    remove new untracked files from the initially clean row worktree.
#    Write the head record before conditionally updating the branch to the integration commit.
# ③ Reject Row trailers in row commits, including commits that bypassed hooks. Use the
#    target's optional stamp check to verify the integrated tip in the main worktree.
# ④ Recheck target cleanliness before merging the verified tip with --no-commit.
#    The merge setting defaults to --no-ff. Snapshot the merged tree. The optional status
#    command writes configured plan paths and a file of key-value trailers. Optional baseline
#    shrinking runs after recording and may update only its declared paths. Run commands
#    through ap-run.sh with the configured time limit. Validate HEAD, MERGE_HEAD, tree paths,
#    untracked files, and the final stamp. Commit as "Merge: <row> (<branch>)", with Row and
#    allowed recorded trailers. Without status recording, the main agent updates the plan.
#    Run pre-merge-commit explicitly. Git runs pre-commit and commit-msg during commit.
#    On failure, abort only a merge owned by this run. Stage command-owned paths before
#    aborting so Git rolls them back. Leave and report unrelated changes. Signals arriving
#    during commit take effect after checking whether the commit already landed.
# ⑤ Confirm that the current row branch tip is an ancestor of the target.
# ⑥ Mark the row done and clear its PID.
# ⑦ Remove the worktree, then delete the branch with git branch -d. Worktree removal
#    requires a clean worktree and also removes ignored files, including local .env files.
#
# Missing optional settings are skipped. Malformed settings stop the merge.
# Prints the merge hash. Use the exit status when running in the background.
# Exit codes:
#     0  Merge and cleanup completed
#     1  Integrated tree check failed
#     2  Usage, configuration, state, review, stamp, merge, or cleanup failure
#     3  Target integration conflict
#     4  Status recording, baseline shrinking, final tree validation, or hook failure.
#        A user-approval request leaves the row for hold-decision. Other acceptance
#        failures go back to the row worktree, and command/configuration errors can be retried.
#     5  Setup or diagnosis failed after integration
#    10  User approval missing for an intent diff or T1 / irreversible change
#    11  A check or acceptance command reported an unmet prerequisite
# 128+n  Interrupted by signal n
main() {
set -u
# In Bash 5.2, disable patsub_replacement so ampersands in configuration substitutions stay literal.
shopt -u patsub_replacement 2>/dev/null || true
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "merge-row: $*" >&2; exit 2; }
say() { echo "merge-row: $*"; }
command -v jq >/dev/null || die "jq is required"

root="."; state_dir=""; row=""; t1_ok=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root requires a directory"; root="$2"; shift 2 ;;
    --state-dir) [ $# -ge 2 ] || die "--state-dir requires a directory"; state_dir="$2"; shift 2 ;;
    --t1-approved) t1_ok=1; shift ;;
    -*) die "Unknown option $1" ;;
    *) [ -z "$row" ] || die "Specify only one row"; row="$1"; shift ;;
  esac
done
[ -n "$row" ] || die "Usage: merge-row.sh [--root <dir>] [--state-dir <dir>] [--t1-approved] <row>"
# A row ID becomes a state filename and a Row trailer value, so reject path separators,
# whitespace, and control characters. The project's commit-msg hook enforces its own ID syntax.
case "$row" in */*|.*|*[[:space:]]*|*[[:cntrl:]]*) die "Invalid row ID: '$row'" ;; esac

canon() { (cd "$1" 2>/dev/null && pwd -P); }
main_wt=$(git -C "$root" worktree list --porcelain 2>/dev/null | awk '/^worktree /{ print substr($0, 10); exit }')
[ -n "$main_wt" ] || die "Outside a Git repository: use --root <dir>"
main_wt=$(canon "$main_wt") || die "Could not enter the main worktree"
rs() { "$here/rowstate.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} "$@"; }
st() { rs get "$row" "$1" 2>/dev/null || true; }
cfg() { "$here/ap-config.sh" --root "$main_wt" "$@"; }
mg() { git -C "$main_wt" "$@"; }
[ -n "$state_dir" ] || state_dir=$(rs dir) || exit 2
. "$here/aplock.sh"
trap lock_release EXIT
lock_take "$(dirname "$state_dir")/check.lock" 0 "merge-row.sh(row $row)" || die "Could not acquire the check and merge lock"

# Skip missing optional settings and reject malformed ones.
opt() { cfg --optional "$1" || die "Could not read setting \"$1\". Fix ## autopilot in CLAUDE.md and retry."; }
# The GitHub review job or a person merges in PR mode. A local merge would diverge from the remote.
[ "$(opt "review env")" != github-pr ] || die "Setting \"review env\" is github-pr. Submit the PR with pr-row.sh submit <row> (SKILL §3b)."
stamp_cmd=$(opt "stamp check") || exit 2
intent_cmd=$(opt "intent diff") || exit 2
full_cmd=$(opt "full check") || exit 2
merge_opt=$(opt "merge") || exit 2
[ -n "$merge_opt" ] || merge_opt="--no-ff"
record_cmd=$(opt "record status") || exit 2
shrink_cfg=$(opt "shrink baselines") || exit 2
shrink_cmd=""; shrink_in=(); shrink_out=()
if [ -n "$shrink_cfg" ]; then
  shrink_cmd="${shrink_cfg#*: }"
  read -r -a shrink_globs <<< "${shrink_cfg%%: *}"
  for g in "${shrink_globs[@]}"; do shrink_in+=(":(glob)$g"); shrink_out+=(":(exclude,glob)$g"); done
fi
recorded=0
# Status recording may only write paths matched by the configured plan file pathspecs.
. "$here/plan-record.bash"
plan_in=(); plan_out=()
if [ -n "$record_cmd" ]; then
  plan_glob=$(cfg "plan files") || exit 2
  read -r -a plan_globs <<< "$plan_glob"
  for g in "${plan_globs[@]}"; do plan_in+=(":(glob)$g"); plan_out+=(":(exclude,glob)$g"); done
fi
# Stage plan and baseline paths before aborting so Git also rolls back those paths.
own_in=(${plan_in[@]+"${plan_in[@]}"} ${shrink_in[@]+"${shrink_in[@]}"})
own_out=(${plan_out[@]+"${plan_out[@]}"} ${shrink_out[@]+"${shrink_out[@]}"})
stage_own() { [ "${#own_in[@]}" -eq 0 ] || mg add -u -- "${own_in[@]}"; }
# Step ④ uses git hook run (Git 2.36+) to call pre-merge-commit before committing.
mg hook run -h 2>&1 | grep -q -e '--ignore-missing' || die "Git 2.36 or later is required to run the pre-merge-commit hook with 'git hook run --ignore-missing'"
for k in "record status:$record_cmd" "shrink baselines:$shrink_cmd"; do
  [ -n "${k#*:}" ] || continue
  case " $merge_opt " in
    *" --no-ff "*) ;;
    *) die "Setting \"${k%%:*}\" is used in the merge commit. Setting \"merge\" must include --no-ff (currently '$merge_opt')." ;;
  esac
done

# ① Verify state, recorded values, and cleanliness.
rs exists "$row" || die "No state file for row $row ($state_dir)"
status=$(st status)
case "$status" in
  "merge-pending"|done) ;;
  hold-*) die "Row $row is $status. Leaving the branch in place." ;;
  *) die "Row $row is '$status'. Only 'merge-pending' rows can merge." ;;
esac
if [ "$status" = "merge-pending" ]; then
  probs=$(rs check "$row") || die "The row state file does not match the schema:
$probs"
fi
branch=$(st branch); wt=$(st worktree); head=$(st head)
[ -n "$branch" ] || die "No branch recorded for row $row"
target=$(mg symbolic-ref --short -q HEAD) || die "The main worktree $main_wt must be on the target branch"
[ "$branch" != "$target" ] || die "The row branch ($branch) is the target branch"
# An interrupted step ④ leaves this row branch in MERGE_HEAD in the main worktree.
if mh=$(mg rev-parse -q --verify MERGE_HEAD); then
  if bt=$(mg rev-parse -q --verify "refs/heads/$branch") && mg merge-base --is-ancestor "$mh" "$bt"; then
    # Stage paths owned by the interrupted operation so merge --abort rolls them back.
    # Preserve all other changes for the cleanliness check below.
    stage_own >/dev/null 2>&1
    mg merge --abort || die "Could not abort the previous target merge in the main worktree. Check git status."
    say "① Aborted the previous target merge in the main worktree (MERGE_HEAD ${mh:0:12})"
  else
    die "The main worktree $main_wt has an unrelated merge in progress (MERGE_HEAD $mh). Inspect it before running git merge --abort."
  fi
fi
[ -z "$(mg status --porcelain --untracked-files=no)" ] || die "The main worktree $main_wt has uncommitted changes. Clean the target branch and retry."
target_sha=$(mg rev-parse HEAD) || die "Could not read the target branch"
if ! tip=$(mg rev-parse -q --verify "refs/heads/$branch"); then
  if [ "$status" = done ]; then say "Row $row is already done and branch $branch has been removed"; exit 0; fi
  die "Row branch $branch is missing"
fi

# gates <tip>: Require a review verdict before changing the tip, even for an empty row.
# Keep the verdict path in verdict_f for the preview tree comparison in step ②.
verdict_f=""
gates() {
  # The most stringent review level among the changed files determines whether PASS is required.
  levels=$(opt "review levels") || exit 2
  [ -n "$levels" ] || levels="code=2 test=1 docs=0"
  level_of() { local t; for t in $levels; do [ "${t%%=*}" != "$1" ] || { echo "${t#*=}"; return; }; done; echo 0; }
  # change-kind.sh classifies paths using target-side settings. Plans use the documentation review level.
  local kinds
  kinds=$(mg diff --no-renames --name-only "$target_sha...$1" | "$here/change-kind.sh" --root "$main_wt") || die "change-kind.sh could not classify the changed files"
  need=0; need_why=""; nfiles=0
  while IFS=$'\t' read -r k f; do
    [ -n "$f" ] || continue
    nfiles=$((nfiles + 1))
    [ "$k" != plan ] || k=docs
    case "$k" in docs) n=$(level_of docs) ;; test) n=$(level_of test) ;; code) n=$(level_of code) ;; esac
    if [ "$n" -gt "$need" ]; then need="$n"; need_why="$k $f"; fi
  done <<< "$kinds"
  if [ "$nfiles" -eq 0 ]; then
    for t in $levels; do [ "${t#*=}" -le "$need" ] || need="${t#*=}"; done
    need_why="none (rows without repository changes require the highest review level)"
  fi
  # A nonzero review level requires a finalized PASS bound to the tree being merged.
  # A differing tree has unreviewed changes.
  # For a target integration commit created by step ②, compare the first parent.
  if [ "$need" -gt 0 ]; then
    local rt c="$1" vv
    verdict_f=$(st verdict)
    [ -n "$verdict_f" ] || die "A review verdict is required (changed files: $need_why, review levels '$levels'). Run review-check.sh $row, then verdict.sh finalize <draft> PASS --review <reviewer JSON>"
    [ -f "$verdict_f" ] || die "Verdict file $verdict_f is missing for row $row. Run review-check.sh and verdict.sh again."
    vv=$(jq -r --arg r "$row" 'if .final == true and .row == $r then (.value // "missing") else "not a finalized verdict" end' "$verdict_f" 2>/dev/null) || vv="unreadable"
    [ "$vv" = PASS ] || die "Row $row has no PASS verdict ($vv, $verdict_f). Rework FAIL, use hold-decision for ESCALATE, or review again for ERROR."
    jq -e '(.reversible | type == "boolean") and (.evidence | type == "string" and test("\\S"))' "$verdict_f" >/dev/null ||
      die "The PASS verdict for row $row lacks reviewer reversibility and rationale. Review again."
    rt=$(jq -r '.tree // ""' "$verdict_f")
    while [ -z "$rt" ] || [ "$rt" != "$(mg rev-parse "$c^{tree}")" ]; do
      if [ -n "$rt" ] && p2=$(mg rev-parse -q --verify "$c^2") && mg merge-base --is-ancestor "$p2" "$target_sha"; then c=$(mg rev-parse "$c^1"); continue; fi
      die "The reviewed tree (${rt:-unrecorded}) differs from the tree at tip ${1:0:12}. Review the new tip (review-check.sh $row, then verdict.sh finalize)."
    done
  fi
}

# A completed merge resumes at ⑤. A row still at its base receives an empty commit.
# Refuse other already-integrated tips.
resume=0
if [ "$status" = "merge-pending" ] && mg merge-base --is-ancestor "$tip" "$target_sha"; then
  for c in $(mg rev-list --merges --ancestry-path "$tip..HEAD"); do
    if [ "$(mg log -1 --format='%(trailers:key=Row,valueonly)' "$c" | head -n 1)" = "$row" ] && mg rev-list --parents -1 "$c" | tr ' ' '\n' | sed 1d | grep -qxF "$tip"; then
      resume=1; break
    fi
  done
  if [ "$resume" -eq 0 ]; then
    base_c=$(mg rev-parse -q --verify "$(st base)^{commit}") || base_c=""
    [ -n "$base_c" ] && [ "$tip" = "$base_c" ] || die "Branch tip ${tip:0:12} is already in $target without a merge-row.sh merge commit (Row: $row). Check the target branch for a merge that skipped review gates and status recording."
    [ -n "$wt" ] || die "No worktree recorded for row $row"
    wt_c=$(canon "$wt") || die "Recorded worktree $wt does not exist"
    [ "$wt_c" != "$main_wt" ] || die "The recorded worktree is the main worktree. The row requires its own worktree."
    [ "$(git -C "$wt_c" symbolic-ref --short -q HEAD)" = "$branch" ] || die "Worktree $wt_c is not on row branch $branch"
    [ "$(git -C "$wt_c" rev-parse HEAD)" = "$tip" ] && [ "$(git -C "$wt_c" rev-parse -q --verify "$head^{commit}")" = "$tip" ] || die "Branch tip ($tip) differs from the recorded head ($head)"
    [ -z "$(git -C "$wt_c" status --porcelain)" ] || die "Row worktree $wt_c has uncommitted changes although the branch tip is the base commit"
    gates "$tip"
    git -C "$wt_c" commit -q --allow-empty -m "Row $row: no repository changes (work outside the repository)" || die "Could not create an empty commit in the row worktree. See hook output above."
    tip=$(git -C "$wt_c" rev-parse HEAD); head="$tip"
    rs set "$row" head="$tip" || exit 2
    say "① The row branch has no commits after base. Created empty commit ${tip:0:12} for the standard merge path."
  fi
fi

# stamp_ok <commit>: Run the target's stamp checker in the main worktree.
stamp_ok() {
  local c="${stamp_cmd//<commit>/$1}"
  c="${c//<target>/$target_sha}"
  (cd "$main_wt" && bash -c "$c")
}

if [ "$status" = "merge-pending" ] && ! mg merge-base --is-ancestor "$tip" "$target_sha"; then
  [ -n "$wt" ] || die "No worktree recorded for row $row"
  wt_c=$(canon "$wt") || die "Recorded worktree $wt does not exist"
  [ "$wt_c" != "$main_wt" ] || die "The recorded worktree is the main worktree. The row requires its own worktree."
  [ "$(git -C "$wt_c" symbolic-ref --short -q HEAD)" = "$branch" ] || die "Worktree $wt_c is not on row branch $branch"
  # Recover a target-side MERGE_HEAD or a head record pointing to an unpublished integration commit.
  if mh=$(git -C "$wt_c" rev-parse -q --verify MERGE_HEAD); then
    mg merge-base --is-ancestor "$mh" "$target_sha" || die "Row worktree $wt_c has an unrelated merge in progress (MERGE_HEAD $mh). Inspect it before running git merge --abort."
    git -C "$wt_c" merge --abort >/dev/null 2>&1 || git -C "$wt_c" reset -q --merge || die "Could not abort the previous target integration"
    say "① Aborted the previous target integration (MERGE_HEAD ${mh:0:12})"
  fi
  if [ -n "$head" ] && [ "$tip" != "$(git -C "$wt_c" rev-parse -q --verify "$head^{commit}")" ] &&
     [ "$(git -C "$wt_c" rev-parse -q --verify "$head^1")" = "$tip" ] &&
     h2=$(git -C "$wt_c" rev-parse -q --verify "$head^2") && mg merge-base --is-ancestor "$h2" "$target_sha"; then
    rs set "$row" head="$tip" || exit 2
    say "① The previous run stopped before updating the branch to ${head:0:12}. Restored the recorded head to branch tip ${tip:0:12}."
    head="$tip"
  fi
  [ "$tip" = "$(git -C "$wt_c" rev-parse "$head" 2>/dev/null)" ] || die "Branch tip ($tip) differs from the recorded head ($head). Check commits added since merge-pending with changeset.sh, then update the head record."
  [ -z "$(git -C "$wt_c" status --porcelain)" ] || die "Row worktree $wt_c has uncommitted or untracked files. The tree to merge would differ from the checked tree."

  gates "$tip"

  need_approval=0
  # Honor any existing T1 or irreversible verdict even when review is optional.
  decision=${verdict_f:-$(st verdict)}
  if [ -n "$decision" ] && jq -e '.t1 == true or .reversible == false' "$decision" >/dev/null; then need_approval=1; fi
  # Run the target's intent diff before trusting the row branch's checks and hooks.
  if [ -n "$intent_cmd" ]; then
    c="${intent_cmd//<base>/$target_sha}"
    if ! iout=$(cd "$main_wt" && bash -c "$c \"\$1\"" merge-row "$tip" 2>&1); then
      echo "$iout"
      die "The \"intent diff\" command failed ($c $tip)"
    fi
    if [ -n "$iout" ]; then
      echo "$iout"
      if [ "$t1_ok" -ne 1 ]; then
        echo "merge-row: intent diff found changes to intent checks or verification infrastructure in row $row. The row stays merge-pending. Once the user commits approval in the target plan, retry with --t1-approved." >&2
        exit 10
      fi
      need_approval=1
    fi
  else
    say "The \"intent diff\" setting is unset. Skipping the T1 check for changes to intent checks and verification infrastructure."
  fi

  if [ "$need_approval" -eq 1 ] && ! "$here/verdict.sh" --root "$main_wt" approval "$row" "$target_sha"; then
    echo "merge-row: An approved: line from the user is required below row $row on the target branch" >&2
    exit 10
  fi

  # ② Integrate the target.
  if ! mg merge-base --is-ancestor "$target_sha" "$tip"; then
    ar_pid=""
    # Roll back integration and remove untracked files created after the cleanliness check.
    abort_reflect() {
      git -C "$wt_c" merge --abort >/dev/null 2>&1 || git -C "$wt_c" reset -q --merge >/dev/null 2>&1
      git -C "$wt_c" clean -fdq >/dev/null 2>&1
    }
    on_sig() {
      trap '' INT TERM HUP
      if [ -n "$ar_pid" ]; then kill -TERM "$ar_pid" 2>/dev/null; wait "$ar_pid" 2>/dev/null; fi
      abort_reflect
      echo "merge-row: Received a signal during step ②. Aborted target integration." >&2
      exit "$1"
    }
    trap 'on_sig 130' INT; trap 'on_sig 143' TERM; trap 'on_sig 129' HUP
    say "② Integrating target $target (${target_sha:0:12}) into the row branch"
    if ! out=$(git -C "$wt_c" merge --no-ff --no-commit "$target_sha" 2>&1); then
      abort_reflect
      echo "$out"
      echo "merge-row: ② Target integration conflict. Aborted the merge. Resolve the conflict or use hold-blocked." >&2
      exit 3
    fi
    # Test the stamp with a commit object for the current index, without moving the branch.
    probe_ok() {
      local probe
      probe=$(git -C "$wt_c" commit-tree "$(git -C "$wt_c" write-tree)" -p "$tip" -p "$target_sha" -m "merge-row stamp probe") || return 1
      stamp_ok "$probe"
    }
    . "$here/gate-lib.bash"
    # reflect_check <command> <name> [environment stage]: Run ap-run in the row worktree.
    # Wait on the background process for prompt signal handling. Roll back on failure or tree changes.
    reflect_check() {
      local out_dir rc marker
      out_dir="$(dirname "$state_dir")/runs/$row/$(date -u +%Y%m%dT%H%M%SZ)-merge-$2"
      say "② Checking the integrated tree: $1"
      (cd "$wt_c" && exec "$here/ap-run.sh" --root "$main_wt" --out "$out_dir" "time limit" -- python3 "$here/with-ports.py" bash -c "$1") &
      ar_pid=$!
      wait "$ar_pid"; rc=$?; ar_pid=""
      if gate_port_error "$rc" "$out_dir"; then
        abort_reflect
        echo "ERROR environment: could not allocate merge check ports ($out_dir/output)" >&2
        exit 5
      elif [ -n "${3:-}" ]; then
        if [ "$rc" -ne 0 ]; then
          abort_reflect
          gate_environment_error "$3" "$out_dir" >&2
          exit 5
        fi
      elif [ -f "$out_dir/output" ] && marker=$(gate_marker "$out_dir/output") && [ -n "$marker" ]; then
        abort_reflect
        printf 'merge-row: ESCALATE\n%s\n' "$marker" >&2
        exit 11
      elif [ "$rc" -ne 0 ]; then
        abort_reflect
        echo "merge-row: ② Integrated tree check exited $rc. Aborted the merge. Output: $out_dir" >&2
        exit 1
      fi
      if ! git -C "$wt_c" diff --quiet || [ -n "$(git -C "$wt_c" ls-files --others --exclude-standard)" ]; then
        abort_reflect
        die "② The check changed the worktree. Aborted the merge."
      fi
    }
    # The matching preview has already passed check and acceptance against the same target.
    v_same=0
    if [ -n "$verdict_f" ] && [ "$(git -C "$wt_c" write-tree)" = "$(jq -r '.preview_tree // ""' "$verdict_f")" ] &&
       [ "$(jq -r '.gates.check.exit' "$verdict_f")" = 0 ]; then v_same=1; fi
    # A matching preview covers both checks. A stamp alone may still require acceptance.
    # A docs-only change can run a docs check or skip the check, including environment setup and diagnosis.
    pick=check; pick_cmd=""
    if [ "$v_same" -eq 0 ]; then
      gate_pick "$main_wt" "$(mg -c core.quotepath=off diff --no-renames --name-only "$target_sha...$tip")" || { abort_reflect; exit 2; }
      if [ "$pick" = check ]; then
        for phase in "env setup" "env doctor"; do
          env_cmd=$(cfg --optional "$phase") || { abort_reflect; exit 2; }
          [ -z "$env_cmd" ] || reflect_check "$env_cmd" "$phase" "$phase"
        done
      fi
    fi
    if [ "$v_same" -eq 1 ]; then
      say "② The integrated tree matches the review preview. Reusing its check and acceptance results."
    elif [ -n "$stamp_cmd" ] && probe_ok >/dev/null 2>&1; then
      say "② The integrated tree already passes the stamp check. Reusing the check result."
    elif [ "$pick" = skip ]; then
      say "② The row changes only documentation (docs check: skip). Skipping the check."
    elif [ "$pick" = docs ]; then
      reflect_check "$pick_cmd" doc-check
    else
      check=$(cfg "check") || { abort_reflect; exit 2; }
      reflect_check "$check" check
      if [ -n "$stamp_cmd" ] && ! probe_ok >/dev/null 2>&1; then
        if [ -z "$full_cmd" ]; then
          out=$(probe_ok 2>&1); abort_reflect; echo "$out"
          die "② The integrated tree still failed the stamp check and \"full check\" is unset. Aborted the merge."
        fi
        say "② The stamp check requires a full check"
        reflect_check "$full_cmd" full-check
        if ! out=$(probe_ok 2>&1); then
          abort_reflect; echo "$out"
          die "② The integrated tree failed the stamp check after the full check. Aborted the merge."
        fi
      fi
    fi
    # Rerun command acceptance against a different integrated tree after the target moves.
    # The reviewed patch is unchanged, so reuse its verdict. Skip missing or non-command acceptance.
    if [ "$v_same" -eq 0 ] && [ -n "$verdict_f" ] && acc_cmd=$("$here/ap-status.sh" --root "$main_wt" --accept-cmd "$row" 2>/dev/null) && [ -n "$acc_cmd" ]; then
      reflect_check "$acc_cmd" accept
    fi
    # Write the head record and update the branch only if it is unchanged. Defer signals between them.
    trap '' INT TERM HUP
    if ! new=$(git -C "$wt_c" commit-tree "$(git -C "$wt_c" write-tree)" -p "$tip" -p "$target_sha" -m "Merge $target into $branch ($row)"); then
      abort_reflect; die "② Could not create the target integration commit. Aborted the merge."
    fi
    rs set "$row" head="$new" || { abort_reflect; exit 2; }
    if ! git -C "$wt_c" update-ref -m "merge-row: integrate $target ($row)" "refs/heads/$branch" "$new" "$tip"; then
      rs set "$row" head="$tip"
      abort_reflect
      die "② Row branch $branch moved during the checks. Aborted integration and kept $tip as the recorded head."
    fi
    git -C "$wt_c" merge --quit >/dev/null 2>&1 || true
    trap - INT TERM HUP
    tip="$new"
    say "② Target integration commit ${tip:0:12}"
  else
    say "② The target is unchanged. Skipping integration."
  fi

  # The final merge commit supplies the Row trailer used by git log to find the completed row.
  # Reject Row trailers on row branch commits even if they bypassed the commit-msg hook.
  rowed=""
  for c in $(mg rev-list "$target_sha..$tip"); do
    [ -z "$(mg log -1 --format='%(trailers:key=Row,valueonly)' "$c")" ] || rowed="$rowed ${c:0:12}"
  done
  [ -z "$rowed" ] || die "A row branch commit contains a Row: trailer (${rowed# }). Remove it and update the recorded head. The merge-row.sh merge commit will close the row."

  # ③ Verify the stamp at the branch tip.
  if [ -n "$stamp_cmd" ]; then
    if ! out=$(stamp_ok "$tip" 2>&1); then
      echo "$out"
      die "③ Branch tip ${tip:0:12} failed the stamp check. Stopping before changing the target."
    fi
    say "③ Branch tip ${tip:0:12} passed the stamp check"
  else
    say "③ The \"stamp check\" setting is unset. Skipping verification of the branch tip."
  fi

  # ④ Merge the verified tip without committing, then include status recording in the merge commit.
  [ "$(mg rev-parse HEAD)" = "$target_sha" ] || die "The target branch moved. Retry."
  # Recheck main worktree cleanliness after steps ② and ③.
  [ -z "$(mg status --porcelain --untracked-files=no)" ] || die "The main worktree $main_wt gained uncommitted changes after step ①. Clean the target branch and retry."
  untracked0=$(mg ls-files --others --exclude-standard)
  rec_pid=""; shr_pid=""; hook_pid=""; work=""
  same_merge() { [ "$(mg rev-parse HEAD)" = "$target_sha" ] && [ "$(mg rev-parse -q --verify MERGE_HEAD)" = "$tip" ]; }
  # Undo only this run's merge. Stage plan files first so merge --abort rolls them back.
  # Preserve any unrelated worktree changes.
  # Return 1 for manual recovery if HEAD or MERGE_HEAD moved.
  undo4() {
    local h mh left
    [ -z "$work" ] || rm -rf "$work"
    work=""
    h=$(mg rev-parse HEAD)
    if [ "$h" != "$target_sha" ]; then
      echo "merge-row: Target HEAD moved from ${target_sha:0:12} to ${h:0:12}. Left the merge state in place." >&2
      return 1
    fi
    mh=$(mg rev-parse -q --verify MERGE_HEAD) || return 0
    if [ "$mh" != "$tip" ]; then
      echo "merge-row: MERGE_HEAD is ${mh:0:12} instead of the reviewed tip ${tip:0:12}. Left the merge state in place." >&2
      return 1
    fi
    stage_own >/dev/null 2>&1
    if ! out=$(mg merge --abort 2>&1); then
      echo "$out" >&2
      echo "merge-row: git merge --abort failed" >&2
      return 1
    fi
    left=$(mg status --porcelain --untracked-files=no)
    [ -z "$left" ] || echo "merge-row: Changes left in the main worktree after aborting the merge:
$left" >&2
    return 0
  }
  manual4() { echo "merge-row: $*: inspect the main worktree $main_wt (git status, git log -1, git merge --abort)" >&2; exit 2; }
  fail4() {
    echo "merge-row: $*" >&2
    undo4 || manual4 "④ Could not abort the target merge"
    echo "merge-row: Aborted the target merge. The target is unchanged and the row remains merge-pending." >&2
    exit 4
  }
  on_sig4() {
    trap '' INT TERM HUP
    local p
    for p in $rec_pid $shr_pid $hook_pid; do kill -TERM "$p" 2>/dev/null; wait "$p" 2>/dev/null; done
    echo "merge-row: Received a signal during step ④" >&2
    undo4 || manual4 "Received a signal during step ④ and could not abort the target merge"
    echo "merge-row: Aborted the target merge" >&2
    exit "$1"
  }
  trap 'on_sig4 130' INT; trap 'on_sig4 143' TERM; trap 'on_sig4 129' HUP
  # shellcheck disable=SC2086 # The setting can contain multiple options.
  if ! out=$(mg merge $merge_opt --no-commit "$tip" 2>&1); then
    echo "$out"
    undo4 || manual4 "④ The target merge failed and could not be aborted"
    die "④ The target merge failed. The target is unchanged."
  fi
  if ! mg rev-parse -q --verify MERGE_HEAD >/dev/null; then
    # Fast-forwarding is allowed only when status recording does not require a merge commit.
    trap - INT TERM HUP
    say "④ Fast-forwarded $target to $(mg rev-parse --short HEAD). A Row trailer requires a merge commit."
  else
    # Compare paths changed by status recording and baseline shrinking against this snapshot.
    snap=$(mg write-tree) || fail4 "④ Could not read the merge tree"
    mg diff --quiet "$snap" -- || fail4 "④ The worktree differs from the merge tree immediately after the merge"
    work=$(mktemp -d) || fail4 "④ Could not create the temporary directory"
    : > "$work/trailers"
    if [ -n "$record_cmd" ]; then
      if mg cat-file -e "$snap:$roadmap" 2>/dev/null; then
        own_in+=("$roadmap"); own_out+=(":(exclude)$roadmap")
      fi
      c="${record_cmd//<row>/$row}"; c="${c//<tip>/$tip}"; c="${c//<trailers>/$work/trailers}"
      out_dir="$(dirname "$state_dir")/runs/$row/$(date -u +%Y%m%dT%H%M%SZ)-merge-record"
      say "④ Recording status in the merge tree: $c"
      (cd "$main_wt" && exec "$here/ap-run.sh" --root "$main_wt" --out "$out_dir" "time limit" -- bash -c "$c") &
      rec_pid=$!
      wait "$rec_pid"; rc=$?; rec_pid=""
      # Stage the written plan files immediately for both commit and rollback.
      mg add -u -- "${plan_in[@]}" || fail4 "④ Could not stage the plan files written by status recording"
      if [ "$rc" -ne 0 ]; then
        # The legacy status command can request approval with exit 3 or a marker when make masks the exit.
        if [ "$rc" -eq 3 ] || grep -qsE '^([^ :]+: )?User approval required:' "$out_dir/output"; then
          fail4 "④ User approval required: add an approval line under row $row and retry the merge. Output: $out_dir"
        fi
        fail4 "④ Status recording exited $rc. Output: $out_dir"
      fi
      same_merge || fail4 "④ Merge state (HEAD or MERGE_HEAD) changed during status recording. The status command may only write plan files."
      outside=$({ mg diff --name-only "$snap" -- . "${plan_out[@]}"; mg diff --cached --name-only "$snap" -- . "${plan_out[@]}"; } | sort -u)
      [ -z "$outside" ] || fail4 "④ Status recording changed paths outside the configured plan files. Left those paths in place: $(echo $outside)"
      fresh=$(mg ls-files --others --exclude-standard | grep -Fvx -f <(printf '%s\n' "$untracked0") || true)
      [ -z "$fresh" ] || fail4 "④ Status recording left new untracked files. Left them in place: $(echo $fresh)"
      (cd "$main_wt" && changed=() && record_plans "$snap" "$plan_glob" "$row" "$work/plan" &&
        { [ "${#changed[@]}" = 0 ] || git add -A -- "${changed[@]}"; }) || fail4 "④ Could not record plan completion"
      bad=$(grep -v '^[[:space:]]*$' "$work/trailers" | grep -Ev '^[A-Za-z][A-Za-z0-9-]*: .*[^[:space:]]' || true)
      [ -z "$bad" ] || fail4 "④ Status recording produced a trailer without the 'key: value' format: $bad"
      if grep -Eiq '^(Row|Accept-Red):' "$work/trailers"; then
        fail4 "④ Status recording produced a reserved trailer (Row or Accept-Red)"
      fi
    fi
    if [ -n "$shrink_cmd" ]; then
      # Use the tree after recording to check whether shrinking changed only declared paths.
      snap2=$(mg write-tree) || fail4 "④ Could not read the tree after status recording"
      out_dir="$(dirname "$state_dir")/runs/$row/$(date -u +%Y%m%dT%H%M%SZ)-merge-shrink"
      say "④ Shrinking baselines in the merge tree: $shrink_cmd"
      (cd "$main_wt" && exec "$here/ap-run.sh" --root "$main_wt" --out "$out_dir" "time limit" -- bash -c "$shrink_cmd") &
      shr_pid=$!
      wait "$shr_pid"; rc=$?; shr_pid=""
      # Stage written baseline paths immediately for both commit and rollback.
      mg add -u -- "${shrink_in[@]}" || fail4 "④ Could not stage the updated baselines"
      [ "$rc" -eq 0 ] || fail4 "④ Baseline shrinking exited $rc. A baseline may have grown or the command failed. Output: $out_dir"
      same_merge || fail4 "④ Merge state (HEAD or MERGE_HEAD) changed during baseline shrinking. The shrink command may only write declared paths."
      outside=$({ mg diff --name-only "$snap2" -- . "${shrink_out[@]}"; mg diff --cached --name-only "$snap2" -- . "${shrink_out[@]}"; } | sort -u)
      [ -z "$outside" ] || fail4 "④ Baseline shrinking changed undeclared paths. Left those paths in place: $(echo $outside)"
      fresh=$(mg ls-files --others --exclude-standard | grep -Fvx -f <(printf '%s\n' "$untracked0") || true)
      [ -z "$fresh" ] || fail4 "④ Baseline shrinking left new untracked files. Left them in place: $(echo $fresh)"
      shrunk=$(mg diff --cached --name-only "$snap2" -- "${shrink_in[@]}")
      if [ -n "$shrunk" ]; then say "④ Files updated by baseline shrinking and included in the merge commit: $(echo $shrunk)"; else say "④ Baseline shrinking changed no files"; fi
    fi
    if [ -n "$record_cmd$shrink_cmd" ] && [ -n "$stamp_cmd" ]; then
      probe=$(mg commit-tree "$(mg write-tree)" -p "$target_sha" -p "$tip" -m "merge-row status stamp probe") || fail4 "④ Could not create the stamp check probe commit"
      if ! out=$(stamp_ok "$probe" 2>&1); then
        echo "$out"
        fail4 "④ The merge tree failed the stamp check after status recording and baseline shrinking. Check which files changed and whether the updated stamp covers them."
      fi
    fi
    {
      printf 'Merge: %s (%s)\n\nRow: %s\n' "$row" "$branch" "$row"
      grep -v '^[[:space:]]*$' "$work/trailers" || true
    } > "$work/msg"
    # Before committing, verify merge ownership and restrict changes to the owned paths.
    same_merge || fail4 "④ The merge state (HEAD or MERGE_HEAD) changed before commit"
    idx=$(mg write-tree) || fail4 "④ Could not read the tree to commit"
    if [ -n "$record_cmd$shrink_cmd" ]; then
      [ -z "$(mg diff --name-only "$snap" "$idx" -- . "${own_out[@]}")" ] || fail4 "④ The tree to commit differs from the merge tree outside the plan and baseline paths"
    else
      [ "$idx" = "$snap" ] || fail4 "④ The tree to commit differs from the merge tree"
    fi
    # git commit does not invoke pre-merge-commit when completing a merge.
    # Run the hook explicitly in the background so wait can handle signals.
    (cd "$main_wt" && exec git hook run --ignore-missing pre-merge-commit) &
    hook_pid=$!
    wait "$hook_pid"; rc=$?; hook_pid=""
    [ "$rc" -eq 0 ] || fail4 "④ The pre-merge-commit hook refused the merge (exit $rc, see output above)"
    # Defer signal handling until the commit completes. A committed merge resumes at ⑤.
    # Keep signals enabled so Git and hooks receive foreground signals such as Ctrl-C.
    sig=""
    trap 'sig=130' INT; trap 'sig=143' TERM; trap 'sig=129' HUP
    mg commit -q -F "$work/msg" > "$work/commit.out" 2>&1
    crc=$?
    trap - INT TERM HUP
    if [ "$(mg rev-parse -q --verify HEAD^1)" = "$target_sha" ] && [ "$(mg rev-parse -q --verify HEAD^2)" = "$tip" ]; then
      [ "$crc" -eq 0 ] || { cat "$work/commit.out"; say "Warning: git commit exited $crc after creating the merge commit. Check the post-commit hook."; }
      rm -rf "$work"; work=""
      if [ -n "$sig" ]; then
        echo "merge-row: Received a signal while creating merge commit $(mg rev-parse --short HEAD). Kept the merge. Retry to resume at step ⑤." >&2
        exit "$sig"
      fi
    else
      cat "$work/commit.out"
      if [ -n "$sig" ]; then
        echo "merge-row: Received a signal while creating the merge commit" >&2
        undo4 || manual4 "④ Received a signal while creating the merge commit and could not abort the target merge"
        echo "merge-row: Aborted the target merge" >&2
        exit "$sig"
      fi
      [ "$crc" -ne 0 ] || manual4 "④ git commit succeeded, but HEAD does not point to this row's merge commit"
      trap 'on_sig4 130' INT; trap 'on_sig4 143' TERM; trap 'on_sig4 129' HUP
      fail4 "④ The merge commit was refused. See hook output above."
    fi
    [ -z "$record_cmd" ] || recorded=1
    say "④ Merged into $target: $(mg rev-parse --short HEAD)"
  fi
elif [ "$resume" -eq 1 ]; then
  # The earlier merge commit already includes the status record.
  say "Branch tip ${tip:0:12} is already in a merge commit on $target (Row: $row). Resuming at step ⑤."
  [ -z "$record_cmd" ] || recorded=1
fi

# ⑤ Verify that the current row branch tip is in the target.
now=$(mg rev-parse -q --verify "refs/heads/$branch") || now=""
if [ -z "$now" ] || ! mg merge-base --is-ancestor "$now" HEAD; then
  die "Could not verify the merge. Tip ${now:-missing} of branch $branch is absent from $target. The branch may have moved since merging."
fi
merged=$(mg rev-parse --short HEAD)

if [ "$status" != done ]; then rs set "$row" status=done || exit 2; fi
rs unset "$row" pid pid_start >/dev/null 2>&1 || true
"$here/exec-tests.sh" --root "$main_wt" ${state_dir:+--state-dir "$state_dir"} codex-rules --if-exists >/dev/null 2>&1 || true

if [ -n "$wt" ] && wt_c=$(canon "$wt") && [ "$wt_c" != "$main_wt" ] && mg worktree list --porcelain | grep -qxF "worktree $wt_c"; then
  if ! out=$(mg worktree remove "$wt_c" 2>&1); then
    echo "$out"
    die "Could not remove the dirty worktree $wt_c. Inspect it, then run git worktree remove and git branch -d $branch."
  fi
fi
if ! out=$(mg branch -d "$branch" 2>&1); then
  echo "$out"
  die "Could not finish merge cleanup: git branch -d $branch failed"
fi
say "Done: $row → $target $merged (removed branch $branch)"
if [ "$recorded" -eq 1 ]; then
  echo "Plan file: merge commit $merged contains the status record for row $row"
elif [ -n "$record_cmd" ]; then
  echo "Plan file: row $row was already done. Check any remaining open entry in the target plan (merge $merged)."
else
  echo "Plan file: \"record status\" is unset. Check row $row in the target plan and close the plan if finished (merge $merged)."
fi
exit 0
}

main "$@"; exit
