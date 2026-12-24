#!/bin/bash
# Replay the AI review and comment audit on past PRs to measure their false positives. It never writes to GitHub.
#   review-replay.sh [--dir <repository checkout, default .>] --out <new file> [--reviewer-cmd <command>] <PR number>...
#   review-replay.sh --summary <labeled file>
# Each PR is merged into its base in a temporary worktree and reviewed by "gh-review.sh review" with the current prompts.
# The output holds one JSON object per finding: pr, axis, block, claim, where, evidence and label.
# Comment audit findings use the axis "comment-audit" and also hold a kind. A missing-verify review finding keeps its kind
# and never blocks. Set label to "right" or "wrong", then run --summary.
# The base is the first parent of a merge commit whose second parent is the PR head, and the PR's recorded base otherwise.
# Missing commits are fetched from origin. PRs whose row needs hands-on QA are not replayed.
# A --reviewer-cmd runs inside the temporary preview of the PR, so give it an absolute path.
# A PR whose base has an autopilot section without "plan files" (an older format) is not replayed, as its rows cannot be found.
# Exit 0 when every PR was fully replayed, 1 when any was not, 2 for usage or environment errors.
main() {
set -u
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "review-replay: $*" >&2; exit 2; }
command -v jq >/dev/null || die "jq is required"

dir="."; out=""; reviewer_cmd=""; summary=""; prs=()
while [ $# -gt 0 ]; do
  case "$1" in
    --dir|--out|--reviewer-cmd|--summary)
      [ $# -ge 2 ] && [ -n "$2" ] || die "$1 requires a value"
      case "$1" in --dir) dir="$2" ;; --out) out="$2" ;; --reviewer-cmd) reviewer_cmd="$2" ;; --summary) summary="$2" ;; esac
      shift 2 ;;
    -*) die "Unknown option $1" ;;
    *) case "$1" in *[!0-9]*|0*|'') die "PR numbers must be positive integers: $1" ;; esac
       prs+=("$1"); shift ;;
  esac
done

if [ -n "$summary" ]; then
  [ -z "$out" ] && [ "${#prs[@]}" -eq 0 ] || die "--summary takes only the labeled file"
  [ -f "$summary" ] || die "No such file: $summary"
  jq -rs '
    if any(.[]; type != "object" or (.axis | type) != "string" or (.label | IN("", "right", "wrong") | not))
    then error("every line needs an axis and a label of \"\", \"right\" or \"wrong\"") else . end
    | if length == 0 then "No findings" else
        def kind: if .axis == "comment-audit" then " " + (.kind // "other") elif .kind == "missing-verify" then " " + .kind else "" end;
        group_by([.axis, kind, (.block != true)])[]
        | (map(select(.label == "wrong")) | length) as $w
        | (map(select(.label != "")) | length) as $n
        | "\(.[0].axis)\(.[0] | kind) \(if .[0].block == true then "blocking" else "nonblocking" end): false positive rate "
          + (if $n == 0 then "-" else "\($w * 1000 / $n | round / 10)%" end)
          + " (\($w) wrong of \($n) labeled, \(length - $n) unlabeled)"
      end' "$summary" || die "Could not read the labeled file"
  return 0
fi

[ -n "$out" ] || die "--out <new file> is required"
[ "${#prs[@]}" -gt 0 ] || die "Give at least one PR number"
command -v gh >/dev/null || die "gh is required"
git -C "$dir" rev-parse --git-dir >/dev/null 2>&1 || die "$dir is not a Git checkout"
dir=$(cd "$dir" && pwd -P) || die "Could not enter directory $dir"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/review-replay.XXXXXX") || die "Could not create a temporary directory"
# Hooks and signing settings of the checkout must not run for the temporary preview.
g() { git -C "$dir" -c core.hooksPath=/dev/null -c commit.gpgSign=false -c user.name=review-replay -c user.email=review-replay@localhost "$@"; }
drop_preview() {
  [ -e "$tmp/preview" ] || return 0
  g worktree remove --force "$tmp/preview" >/dev/null 2>&1 || { rm -rf "$tmp/preview"; g worktree prune >/dev/null 2>&1; }
}
trap 'drop_preview; rm -rf "$tmp"' EXIT
# gh-review.sh sees no earlier verdicts, so it neither reuses a PASS nor skips the audit. Every other gh call is refused.
mkdir "$tmp/bin" || die "Could not create a temporary directory"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/sh
[ "$#" -eq 5 ] && [ "$1 $2 $4 $5" = "pr view --json comments" ] && { echo '{"comments":[]}'; exit 0; }
echo "review-replay: refused gh $*" >&2; exit 1
GH
chmod +x "$tmp/bin/gh" || die "Could not prepare the gh stand-in"
(umask 077; set -C; : > "$out") 2>/dev/null || die "Could not create $out. An existing file is never overwritten."
echo "review-replay: $out can contain private code. Do not publish or commit it." >&2

have() { g cat-file -e "$1^{commit}" 2>/dev/null; }
# replay <pr> appends the PR's findings to $out. It returns 1 when the review or audit is incomplete.
replay() {
  local pr="$1" meta head base merged parents rc=0 why
  local rdir="$tmp/review-$1"
  fail() { echo "review-replay: PR $pr: $*" >&2; return 1; }
  meta=$(cd "$dir" && gh pr view "$pr" --json headRefOid,baseRefOid,baseRefName,headRefName,title,body,mergeCommit) || { fail "Could not read the PR"; return 1; }
  head=$(jq -r '.headRefOid // ""' <<< "$meta"); base=$(jq -r '.baseRefOid // ""' <<< "$meta")
  merged=$(jq -r '.mergeCommit.oid // ""' <<< "$meta")
  have "$head" || g fetch -q --no-tags origin "refs/pull/$pr/head" || true
  have "$head" || { fail "Head $head is not available"; return 1; }
  if [ -n "$merged" ]; then
    have "$merged" || g fetch -q --no-tags origin "$merged" || true
    have "$merged" || { fail "Merge commit $merged is not available"; return 1; }
    parents=$(g rev-list --parents -n 1 "$merged") || { fail "Could not read merge commit $merged"; return 1; }
    set -- $parents
    [ $# -ne 3 ] || [ "$3" != "$head" ] || base="$2"
  fi
  have "$base" || g fetch -q --no-tags origin "$base" || true
  have "$base" || { fail "Base $base is not available"; return 1; }
  ! g merge-base --is-ancestor "$head" "$base" || { fail "Base $base already contains the head, so there is no diff to review"; return 1; }
  rm -rf "$tmp/settings"; mkdir "$tmp/settings" || { fail "Could not create a temporary directory"; return 1; }
  if g show "$base:CLAUDE.md" > "$tmp/settings/CLAUDE.md" 2>/dev/null && grep -q '^## autopilot' "$tmp/settings/CLAUDE.md"; then
    [ -n "$("$here/../../autopilot/scripts/ap-config.sh" --root "$tmp/settings" --optional "plan files" 2>/dev/null)" ] ||
      { fail "Not replayed: the settings at base $base cannot be read in the current format"; return 1; }
  fi
  drop_preview
  g worktree add -q --detach "$tmp/preview" "$base" >/dev/null || { fail "Could not create the preview worktree"; return 1; }
  g -C "$tmp/preview" merge -q --no-ff --no-edit --no-verify "$head" >/dev/null 2>&1 || { fail "Head does not merge cleanly into base $base"; return 1; }
  jq -r '.body // ""' <<< "$meta" > "$tmp/body"
  env -u GH_TOKEN -u GITHUB_TOKEN -u GITHUB_EVENT_PATH -u GITHUB_EVENT_NAME -u GITHUB_OUTPUT PATH="$tmp/bin:$PATH" \
    GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null \
    "$here/gh-review.sh" review --dir "$tmp/preview" --pr "$pr" --head "$head" --base "$base" \
    --base-ref "$(jq -r '.baseRefName // ""' <<< "$meta")" --branch "$(jq -r '.headRefName // ""' <<< "$meta")" \
    --title "$(jq -r '.title // ""' <<< "$meta")" --body-file "$tmp/body" --out "$rdir" \
    ${reviewer_cmd:+--reviewer-cmd "$reviewer_cmd"} >/dev/null || { fail "The review did not run"; return 1; }
  [ "$(jq -r '.skipped' "$rdir/review.json")" != qa ] || { fail "Not replayed: the row needs hands-on QA, so there is no early review"; return 1; }
  # Normalize review findings the way gh-review.sh does for a verdict.
  jq -c --argjson pr "$pr" '
    def line(f): {pr: $pr} + f + {label: ""};
    ((.reply.findings // [])[] | line({
       axis: (if (.axis | IN("spec", "standards", "gate", "adversarial")) then .axis else "spec" end),
       block: (.block == true and .kind != "missing-verify"), claim: (.claim // "(No description)"), where, evidence}
       + (if .kind == "missing-verify" then {kind} else {} end))),
    (.audit.findings[] | line({axis: "comment-audit", block: false, kind, claim, where, evidence}))' \
    "$rdir/review.json" > "$tmp/lines" || { fail "Could not read the findings"; return 1; }
  cat "$tmp/lines" >> "$out" || die "Could not write $out"
  why=$(jq -r 'if .reply.value == "ERROR" then "The reviewer returned ERROR: \(.reply.note // "")" else empty end' "$rdir/review.json")
  [ -z "$why" ] || { fail "$why"; rc=1; }
  why=$(jq -r '.audit.note' "$rdir/review.json")
  [ -z "$why" ] || { fail "$why"; rc=1; }
  [ "$rc" -ne 0 ] || echo "review-replay: PR $pr: $(wc -l < "$tmp/lines" | tr -d ' ') findings" >&2
  return "$rc"
}
incomplete=()
for pr in "${prs[@]}"; do replay "$pr" || incomplete+=("$pr"); done
[ "${#incomplete[@]}" -eq 0 ] || { echo "review-replay: Incomplete PRs: ${incomplete[*]}" >&2; return 1; }
}

main "$@"; exit
