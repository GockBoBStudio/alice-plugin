#!/bin/bash
# Run mechanical review gates inside a prepared merge preview and write a verdict draft.
# Environment adapters manage row state, locks and worktrees. See plugin/skills/review/verdict.md for the draft format.
# Local adapter: review-check.sh. GitHub adapter: plugin/skills/review/github/gh-review.sh.
#   review-gates.sh --dir <preview directory> --config-root <target worktree> --head <tip commit> --base <target commit>
#                   --out <draft file> --runs <log directory> [--row <ID>] [--target <name>] [--merge ff|clean|conflict]
#                   [--state-dir <row state directory>] [--no-prep] [--no-check] [--no-accept] [--results <gate results JSON>]
# --dir must contain the merged worktree and index. Its index tree is preview_tree. A conflict skips gate commands.
# Read env setup, env doctor, check, full check, needs full and row acceptance from the target-side --config-root.
# Without --row, skip acceptance, area and overlap checks. T1 path and intent diff checks still apply.
# --no-prep skips env setup and env doctor when the environment is prepared separately.
# --no-check delegates the check to CI or another platform gate and records kind external with external: true.
# Run setup and diagnosis only when this gate has acceptance to run. The initial gates_ok is false without a check result.
# --no-accept records the acceptance kind with cmd: null and elsewhere: true for another platform.
# --results supplies {prep, doctor, check, accept, prerequisite, error, platforms} instead of running any gate commands.
# Recompute the changeset, T1 and scope on the target side rather than trusting them from a PR-side artifact.
# Run setup, diagnosis, check (possibly full check), acceptance and a read-only changeset from merge base to head, then write the draft.
# When only docs changed and docs check is configured without stamp check, use the docs gate instead of preparation, diagnosis and check.
# Run plan-lint.sh first if plans changed. If there is nothing to run, record kind skip with exit 0 and cmd null.
# Commands use ap-run.sh with "time limit" from --dir. The draft path is the last output line.
# Exit 0 for passing gates without judgment, 1 for gate failure, 10 for prerequisites or judgment, 3 for execution errors, or 2 for usage.
main() {
set -u
shopt -u patsub_replacement 2>/dev/null || true
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "review-gates: $*" >&2; exit 2; }
say() { echo "review-gates: $*"; }
command -v jq >/dev/null || die "jq is required"
. "$here/jq.bash"

p=""; cfg_root=""; tip=""; target_sha=""; vf=""; runs=""; row=""; target=""; merge=clean; state_dir=""; no_prep=0; no_check=0; no_accept=0; results=""
while [ $# -gt 0 ]; do
  case "$1" in
    --dir) p="${2:-}"; shift 2 ;;
    --config-root) cfg_root="${2:-}"; shift 2 ;;
    --head) tip="${2:-}"; shift 2 ;;
    --base) target_sha="${2:-}"; shift 2 ;;
    --out) vf="${2:-}"; shift 2 ;;
    --runs) runs="${2:-}"; shift 2 ;;
    --row) row="${2:-}"; shift 2 ;;
    --target) target="${2:-}"; shift 2 ;;
    --merge) merge="${2:-}"; shift 2 ;;
    --state-dir) state_dir="${2:-}"; shift 2 ;;
    --no-prep) no_prep=1; shift ;;
    --no-check) no_check=1; shift ;;
    --no-accept) no_accept=1; shift ;;
    --results) results="${2:-}"; shift 2 ;;
    *) die "Unknown argument $1" ;;
  esac
done
[ -n "$p" ] && [ -n "$cfg_root" ] && [ -n "$tip" ] && [ -n "$target_sha" ] && [ -n "$vf" ] && [ -n "$runs" ] ||
  die "Usage: review-gates.sh --dir <preview> --config-root <target worktree> --head <tip> --base <target> --out <draft> --runs <logs> [--row <ID>] [--target <name>] [--merge ff|clean|conflict] [--state-dir <dir>] [--no-prep]"
case "$merge" in ff|clean|conflict) ;; *) die "--merge requires ff, clean or conflict" ;; esac
[ -z "$results" ] || jq -e 'type == "object"' "$results" >/dev/null 2>&1 || die "--results $results must contain a JSON object"
[ -d "$p" ] || die "Preview directory $p is missing"
cfg_root=$(cd "$cfg_root" && pwd -P) || die "Could not enter configuration worktree $cfg_root"
tip=$(git -C "$p" rev-parse -q --verify "$tip^{commit}") || die "Head commit $tip is missing"
target_sha=$(git -C "$p" rev-parse -q --verify "$target_sha^{commit}") || die "Target commit $target_sha is missing"
cfg() { "$here/ap-config.sh" --root "$cfg_root" "$@"; }
acc_kind=""; acc_cmd=""
if [ -n "$row" ]; then
  acc_kind=$("$here/ap-status.sh" --root "$cfg_root" --accept-kind "$row") || die "Row $row is not open in the target plan"
  [ "$acc_kind" != command ] || acc_cmd=$("$here/ap-status.sh" --root "$cfg_root" --accept-cmd "$row") || die "Could not read the acceptance command for row $row"
fi
check_cmd=$(cfg "check") || exit 2
full_cmd=$(cfg --optional "full check") || exit 2
need_cmd=$(cfg --optional "needs full") || exit 2
stamp=$(date -u +%Y%m%dT%H%M%SZ)
mkdir -p "$(dirname "$vf")" "$runs" || die "Could not create draft and log directories"
tmpd=$(mktemp -d "${TMPDIR:-/tmp}/ap-gates.XXXXXX") || die "Could not create a temporary directory"
trap 'rm -rf "$tmpd"' EXIT
error=""
preview_tree=""
[ "$merge" = conflict ] || preview_tree=$(git -C "$p" write-tree) || error="Could not read the preview tree"
mb=$(git -C "$p" merge-base "$target_sha" "$tip")

. "$here/gate-lib.bash"
prep=null; doctor=null; check=null; accept=null; cs=null; marker=""; platforms=null
prefix="$runs/$stamp-review"
if [ -n "$results" ]; then
  # The judge consumes gate results without executing PR code.
  prep=$(jq -c '.prep // null' "$results"); doctor=$(jq -c '.doctor // null' "$results")
  check=$(jq -c '.check // null' "$results"); accept=$(jq -c '.accept // null' "$results")
  platforms=$(jq -c '.platforms // null' "$results")
  marker=$(jq -r '.prerequisite // ""' "$results")
  [ -n "$error" ] || error=$(jq -r '.error // ""' "$results")
else
# Use the optional docs-only gate for eligible changes from merge base to head.
pick=check; pick_cmd=""
[ "$no_check" -eq 0 ] || pick=CI
if [ "$merge" != conflict ] && [ -z "$error" ] && [ "$no_check" -eq 0 ]; then
  gate_pick "$cfg_root" "$(git -C "$p" -c core.quotepath=off diff --no-renames --name-only "$mb" "$tip")" || exit 2
fi
if [ "$merge" != conflict ] && [ -z "$error" ] && [ "$no_prep" -eq 0 ] && { [ "$pick" = check ] || { [ "$pick" = CI ] && [ -n "$acc_cmd" ] && [ "$no_accept" -eq 0 ]; }; }; then
  gate_environment "$cfg_root" "$p" "$prefix" || exit 2
fi
if [ "$merge" != conflict ] && [ -z "$error" ] && [ "$pick" = CI ]; then
  say "Check delegated to CI or another gate"
  check=$(jq -n '{kind: "external", cmd: null, exit: null, out: null, external: true}')
elif [ "$merge" != conflict ] && [ -z "$error" ] && [ "$pick" = skip ]; then
  say "Skipping checks for a docs-only change (docs check: skip)"
  check=$(gate_skipped)
elif [ "$merge" != conflict ] && [ -z "$error" ] && [ "$pick" = docs ]; then
  check=$(run_gate "$cfg_root" "$p" "$prefix-check" "$pick_cmd" | jq '. + {kind: "docs"}')
  [ "$(printf '%s' "$check" | jq '.exit')" != null ] || error="Could not launch the docs check ($(printf '%s' "$check" | jq -r '.out'))"
  [ -n "$error" ] || marker=$(gate_marker "$prefix-check/output")
elif [ "$merge" != conflict ] && [ -z "$error" ]; then
  key_cmd="$check_cmd"; key=check
  if [ -n "$need_cmd" ]; then
    if ! nout=$(cd "$p" && bash -c "${need_cmd//<base>/$mb}" 2>&1) || [ -n "$nout" ]; then
      # Integration work requires full check so a unit-only gate cannot authorize merging it.
      if [ -n "$full_cmd" ]; then key_cmd="$full_cmd"; key="full check"
      else error="The \"needs full\" setting requires integration tests. Add \"full check\" to the target-side CLAUDE.md autopilot section."; fi
    fi
  fi
  if [ -z "$error" ]; then
    check=$(run_gate "$cfg_root" "$p" "$prefix-check" "$key_cmd" | jq --arg k "$key" '. + {kind: $k}')
    [ "$(printf '%s' "$check" | jq '.exit')" != null ] || error="Could not launch the check ($(printf '%s' "$check" | jq -r '.out'))"
    [ -n "$error" ] || marker=$(gate_marker "$prefix-check/output")
  fi
fi
if [ "$merge" != conflict ] && [ -z "$error" ] && [ -z "$marker" ]; then
  if [ -n "$acc_cmd" ] && [ "$no_accept" -eq 1 ]; then
    accept=$(jq -n --arg k "$acc_kind" '{kind: $k, cmd: null, exit: null, out: null, elsewhere: true}')
  elif [ -n "$acc_cmd" ]; then
    accept=$(run_gate "$cfg_root" "$p" "$prefix-accept" "$acc_cmd" | jq --arg k "$acc_kind" '. + {kind: $k}')
    [ "$(printf '%s' "$accept" | jq '.exit')" != null ] || error="Could not launch acceptance ($(printf '%s' "$accept" | jq -r '.out'))"
    [ -n "$error" ] || marker=$(gate_marker "$prefix-accept/output")
  else
    accept=$(jq -n --arg k "$acc_kind" '{kind: (if $k == "" then null else $k end), cmd: null, exit: null, out: null}')
  fi
fi
fi
# Recompute from Git objects even when the judge receives platform results.
retention=""
if [ "$merge" != conflict ] && [ -z "$error" ] && ! git -C "$p" diff --quiet "$mb" "$tip" -- .github/workflows .github/actions; then
  retention=$("$here/artifact-retention.py" "$p" "$mb" "$tip"); rc=$?
  case "$rc" in
    0) retention="" ;;
    1) [ -n "$retention" ] || error="Artifact retention checker failed" ;;
    *) error="Could not check artifact retention (exit $rc)"; retention="" ;;
  esac
fi
# Without a row, inspect only files and T1 candidates.
if [ "$merge" != conflict ] && [ -z "$error" ] && [ -z "$marker" ]; then
  [ -n "$state_dir" ] || { state_dir="$tmpd/rows"; mkdir -p "$state_dir"; }
  csj=$("$here/changeset.sh" --root "$cfg_root" --state-dir "$state_dir" --base "$mb" --head "$tip" ${row:+"$row"} 2>"$tmpd/cs.err"); csrc=$?
  if [ "$csrc" -eq 0 ] || [ "$csrc" -eq 10 ]; then cs="$csj"
  else [ -n "$error" ] || error="changeset.sh exit $csrc: $(head -c 400 "$tmpd/cs.err")"
  fi
fi

jq -n --arg row "${row:--}" --arg head "$tip" --arg tree "$(git -C "$p" rev-parse "$tip^{tree}")" --arg base "$target_sha" \
  --arg target "$target" --arg preview_tree "$preview_tree" --arg merge_base "$mb" --arg merge "$merge" \
  --arg retention "$retention" --arg marker "$marker" --argjson doctor "$doctor" --argjson prep "$prep" --argjson check "$check" --argjson accept "$accept" --argjson cs "$cs" --argjson platforms "$platforms" --arg error "$error" \
  --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
  def ok(g): g == null or g.exit == 0;
  {row: $row, final: false, value: null, created_at: $at,
   head: $head, tree: $tree, base: $base, target: $target, merge_base: $merge_base,
   preview_tree: (if $preview_tree == "" then null else $preview_tree end),
   gates: ({merge: $merge, retention: ($retention | select(. != "") // null), prep: $prep, doctor: $doctor, check: $check, accept: $accept, changeset: $cs} + (if $platforms == null then {} else {platforms: $platforms} end)),
   prerequisite: (if $marker == "" then null else $marker end),
   error: (if $error == "" then null else $error end),
   needs_judgment: (if $cs == null then [] else $cs.needs_judgment end),
   t1: (if $cs == null then false else ($cs.t1_count > 0 or ($cs.intent_diff != null and ($cs.intent_diff.exit != 0 or $cs.intent_diff.output != ""))) end),
   findings: []}
  | .gates_ok = (.gates.retention == null and .error == null and .prerequisite == null and $merge != "conflict" and ($check != null and $check.exit == 0) and ok($prep) and ok($doctor)
                 and ($accept == null or $accept.cmd == null or $accept.exit == 0))' > "$vf.tmp" && mv "$vf.tmp" "$vf" || die "Could not write draft $vf"
summary=$(jq -r '"merge=\(.gates.merge) check=\(.gates.check.exit // "-")\(if (.gates.check.kind // "check") == "check" then "" else "(" + .gates.check.kind + ")" end) accept=\(.gates.accept.kind // "-"):\(.gates.accept.exit // "-") gates_ok=\(.gates_ok) t1=\(.t1) judgment=\(.needs_judgment | length)"' "$vf")
say "Row ${row:--} head ${tip:0:12} · base ${target_sha:0:12} · $summary"
[ -z "$error" ] || say "Could not run the gates: $error"
[ -z "$retention" ] || say "$retention"
[ -z "$marker" ] || printf '%s\n' "$marker"
echo "$vf"
[ -z "$error" ] || exit 3
[ -z "$retention" ] || exit 1
[ -z "$marker" ] || exit 10
[ "$(jq -r '.gates_ok' "$vf")" = true ] || exit 1
[ "$(jq '.needs_judgment | length' "$vf")" -eq 0 ] || exit 10
exit 0
}

main "$@"; exit
